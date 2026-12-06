// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {PayeeRegistry} from "./PayeeRegistry.sol";

/// @notice EIP-3009 (USDC-style) signed transfers. tUSD8 on Aevum implements this.
interface IERC3009 {
    function receiveWithAuthorization(
        address from,
        address to,
        uint256 value,
        uint256 validAfter,
        uint256 validBefore,
        bytes32 nonce,
        uint8 v,
        bytes32 r,
        bytes32 s
    ) external;
}

/// @title PayeeGuardCheckout
/// @notice Stablecoin payments that check WHO you pay before moving money.
///         You pay by registered name, never by a pasted address:
///         - unknown name            -> reverts (no payment to a stranger)
///         - payee not on allowlist -> first payment from you is held in a
///           short escrow until you confirm it; later payments settle instantly
///         - allowlisted payee       -> settles instantly
///         - per-tx cap + daily cap per payer, enforced on every path
///         - gasless path via EIP-3009: the payer signs, anyone (relayer) submits
/// @dev The contract never decides the price: the app must check `amount`
///      matches the invoice/order before calling. Escrow auto-releases 24h after
///      creation so a payer who disappears cannot lock a payee's funds forever;
///      the payer can refund any time before release. NonReentrant on all
///      state-changing payment functions. Shanghai-safe (Solidity 0.8.24).
contract PayeeGuardCheckout is Ownable, ReentrancyGuard {
    using SafeERC20 for IERC20;

    enum EscrowStatus {
        None,
        Held,
        Released,
        Refunded
    }

    struct Escrow {
        address payer;
        address payee;
        uint256 amount;
        uint64 createdAt;
        EscrowStatus status;
    }

    IERC20 public immutable token;
    PayeeRegistry public immutable registry;

    uint256 public maxPerTx;
    uint256 public dailyCap;
    uint256 public constant ESCROW_HOLD = 24 hours;

    mapping(address payee => bool) public allowlisted;
    mapping(address payer => mapping(address payee => bool)) public hasPaidBefore;
    mapping(address payer => mapping(uint256 day => uint256 spent)) public spentToday;
    mapping(bytes32 escrowId => Escrow) public escrows;
    mapping(bytes32 paymentId => bool) public paymentUsed;

    event PaymentSettled(
        bytes32 indexed paymentId, address indexed payer, address indexed payee, uint256 amount, bool gasless
    );
    event PaymentEscrowed(
        bytes32 indexed escrowId,
        bytes32 indexed paymentId,
        address indexed payer,
        address payee,
        uint256 amount
    );
    event EscrowReleased(bytes32 indexed escrowId, address indexed payee, uint256 amount);
    event EscrowRefunded(bytes32 indexed escrowId, address indexed payer, uint256 amount);
    event AllowlistUpdated(address indexed payee, bool allowed);
    event CapsUpdated(uint256 maxPerTx, uint256 dailyCap);

    error UnknownPayee(string name);
    error ZeroAmount();
    error ZeroAddress();
    error PaymentAlreadyUsed(bytes32 paymentId);
    error ExceedsPerTxCap(uint256 amount, uint256 cap);
    error ExceedsDailyCap(uint256 attempted, uint256 cap);
    error EscrowNotFound(bytes32 escrowId);
    error EscrowNotHeld(bytes32 escrowId);
    error NotEscrowPayer();
    error HoldNotExpired();

    constructor(IERC20 token_, PayeeRegistry registry_, uint256 maxPerTx_, uint256 dailyCap_)
        Ownable(msg.sender)
    {
        if (address(token_) == address(0) || address(registry_) == address(0)) revert ZeroAddress();
        token = token_;
        registry = registry_;
        maxPerTx = maxPerTx_;
        dailyCap = dailyCap_;
    }

    // ---- admin ----

    function setAllowlisted(address payee, bool allowed) external onlyOwner {
        if (payee == address(0)) revert ZeroAddress();
        allowlisted[payee] = allowed;
        emit AllowlistUpdated(payee, allowed);
    }

    function setCaps(uint256 maxPerTx_, uint256 dailyCap_) external onlyOwner {
        maxPerTx = maxPerTx_;
        dailyCap = dailyCap_;
        emit CapsUpdated(maxPerTx_, dailyCap_);
    }

    // ---- payments ----

    /// @notice Pay `amount` of tUSD8 to the owner of `name`. Caller must have
    ///         approved this contract first. `paymentId` must be unique per payer.
    function payByName(string calldata name, uint256 amount, bytes32 paymentId)
        external
        nonReentrant
    {
        (address payee,, bool exists) = registry.resolve(name);
        if (!exists) revert UnknownPayee(name);
        _checkPayment(msg.sender, amount, paymentId);
        token.safeTransferFrom(msg.sender, address(this), amount);
        _settleOrEscrow(msg.sender, payee, amount, paymentId, false);
    }

    /// @notice Gasless pay: `from` signed an EIP-3009 ReceiveWithAuthorization
    ///         with `to` = this contract and nonce = authorizationNonce(paymentId).
    ///         Anyone may submit it; `from` needs no tQDAY gas.
    function payByNameWithAuthorization(
        string calldata name,
        address from,
        uint256 amount,
        bytes32 paymentId,
        uint256 validAfter,
        uint256 validBefore,
        uint8 v,
        bytes32 r,
        bytes32 s
    ) external nonReentrant {
        (address payee,, bool exists) = registry.resolve(name);
        if (!exists) revert UnknownPayee(name);
        _checkPayment(from, amount, paymentId);
        IERC3009(address(token)).receiveWithAuthorization(
            from, address(this), amount, validAfter, validBefore, authorizationNonce(paymentId), v, r, s
        );
        _settleOrEscrow(from, payee, amount, paymentId, true);
    }

    /// @notice The EIP-3009 nonce a payer must sign to pay `paymentId` gaslessly.
    function authorizationNonce(bytes32 paymentId) public view returns (bytes32) {
        return keccak256(abi.encode(address(this), paymentId));
    }

    // ---- escrow ----

    /// @notice The payer releases a held first payment to the payee.
    function releaseEscrow(bytes32 escrowId) external nonReentrant {
        Escrow storage e = escrows[escrowId];
        if (e.status == EscrowStatus.None) revert EscrowNotFound(escrowId);
        if (e.status != EscrowStatus.Held) revert EscrowNotHeld(escrowId);
        if (msg.sender != e.payer) revert NotEscrowPayer();
        e.status = EscrowStatus.Released;
        hasPaidBefore[e.payer][e.payee] = true;
        token.safeTransfer(e.payee, e.amount);
        emit EscrowReleased(escrowId, e.payee, e.amount);
    }

    /// @notice After the 24h hold anyone (e.g. the payee) can trigger release.
    function releaseEscrowAfterHold(bytes32 escrowId) external nonReentrant {
        Escrow storage e = escrows[escrowId];
        if (e.status == EscrowStatus.None) revert EscrowNotFound(escrowId);
        if (e.status != EscrowStatus.Held) revert EscrowNotHeld(escrowId);
        if (block.timestamp < uint256(e.createdAt) + ESCROW_HOLD) revert HoldNotExpired();
        e.status = EscrowStatus.Released;
        hasPaidBefore[e.payer][e.payee] = true;
        token.safeTransfer(e.payee, e.amount);
        emit EscrowReleased(escrowId, e.payee, e.amount);
    }

    /// @notice The payer refunds a held first payment to themselves.
    function refundEscrow(bytes32 escrowId) external nonReentrant {
        Escrow storage e = escrows[escrowId];
        if (e.status == EscrowStatus.None) revert EscrowNotFound(escrowId);
        if (e.status != EscrowStatus.Held) revert EscrowNotHeld(escrowId);
        if (msg.sender != e.payer) revert NotEscrowPayer();
        e.status = EscrowStatus.Refunded;
        token.safeTransfer(e.payer, e.amount);
        emit EscrowRefunded(escrowId, e.payer, e.amount);
    }

    function escrowIdFor(address payer, address payee, bytes32 paymentId)
        public
        pure
        returns (bytes32)
    {
        return keccak256(abi.encode(payer, payee, paymentId));
    }

    // ---- internal ----

    function _checkPayment(address payer, uint256 amount, bytes32 paymentId) internal {
        if (amount == 0) revert ZeroAmount();
        if (paymentUsed[paymentId]) revert PaymentAlreadyUsed(paymentId);
        if (amount > maxPerTx) revert ExceedsPerTxCap(amount, maxPerTx);
        uint256 day = block.timestamp / 1 days;
        uint256 spent = spentToday[payer][day] + amount;
        if (spent > dailyCap) revert ExceedsDailyCap(spent, dailyCap);
        paymentUsed[paymentId] = true;
        spentToday[payer][day] = spent;
    }

    function _settleOrEscrow(
        address payer,
        address payee,
        uint256 amount,
        bytes32 paymentId,
        bool gasless
    ) internal {
        if (allowlisted[payee] || hasPaidBefore[payer][payee]) {
            hasPaidBefore[payer][payee] = true;
            token.safeTransfer(payee, amount);
            emit PaymentSettled(paymentId, payer, payee, amount, gasless);
        } else {
            bytes32 escrowId = escrowIdFor(payer, payee, paymentId);
            escrows[escrowId] = Escrow({
                payer: payer,
                payee: payee,
                amount: amount,
                createdAt: uint64(block.timestamp),
                status: EscrowStatus.Held
            });
            emit PaymentEscrowed(escrowId, paymentId, payer, payee, amount);
        }
    }
}
