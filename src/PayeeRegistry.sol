// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {EIP712} from "@openzeppelin/contracts/utils/cryptography/EIP712.sol";
import {ECDSA} from "@openzeppelin/contracts/utils/cryptography/ECDSA.sol";
import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";

/// @title PayeeRegistry
/// @notice Confirmation-of-Payee registry for Aevum: human-readable names map to
///         addresses, and an address can only claim a name by signing for it.
///         Built for the Aevum Builder Challenge #1 (QDay x DoraHacks), track
///         "Confirmation of Payee". Testnet only; tUSD8 has no value.
/// @dev Typosquat protection has two layers:
///      1. Skeleton collision: names that differ only by separators (`-`/`_`) or
///         case map to the same skeleton and cannot both be registered
///         ("acme-pay" vs "acme_pay" vs "acmePay").
///      2. Edit-distance guard: a new name within Levenshtein distance 1 of any
///         existing name is rejected ("acme-poy" vs "acme-pay"). The check scans
///         registered names with an early-abort threshold of 2, so it stays cheap
///         at the registry sizes a payee directory realistically reaches; the
///         frontend additionally warns on distance-2 near-misses via `suggest`.
contract PayeeRegistry is EIP712, Ownable {
    bytes32 public constant REGISTER_TYPEHASH =
        keccak256("RegisterName(string name,address owner,uint256 nonce)");

    /// @notice Per-owner registration nonce. The signed struct commits to the
    ///         owner's current nonce, so a registration signature is single-use:
    ///         after a name is revoked (by its owner or by the admin), replaying
    ///         the old, publicly visible signature cannot re-list the name —
    ///         only a fresh signature from the owner can register again.

    struct Payee {
        address owner;
        bool verified;
        uint64 registeredAt;
    }

    mapping(string name => Payee) private _payees;
    mapping(string skeleton => string name) private _bySkeleton;
    mapping(address owner => string name) private _primaryName;
    mapping(address owner => uint256) public nonces;
    string[] private _names;

    event NameRegistered(string indexed name, address indexed owner);
    event NameRevoked(string indexed name, address indexed owner);
    event VerifiedChanged(string indexed name, bool verified);

    error InvalidName();
    error NameTaken();
    error SkeletonTaken(string existingName);
    error TooSimilar(string existingName);
    error NotFound();
    error BadSignature();
    error NotNameOwner();

    constructor() EIP712("PayeeRegistry", "1") Ownable(msg.sender) {}

    /// @notice Register `name` for `owner`. Anyone may submit the transaction
    ///         (relayer-friendly), but the EIP-712 signature must come from `owner`
    ///         over (name, owner, nonce), so only the address itself can claim its
    ///         name — and each signature works exactly once.
    function register(string calldata name, address owner, bytes calldata signature) external {
        if (!_validName(name)) revert InvalidName();
        if (_payees[name].owner != address(0)) revert NameTaken();
        if (owner == address(0)) revert BadSignature();
        uint256 nonce = nonces[owner];
        if (_recoverRegisterSigner(name, owner, nonce, signature) != owner) revert BadSignature();
        nonces[owner] = nonce + 1;

        string memory skeleton = _skeleton(name);
        string memory clash = _bySkeleton[skeleton];
        if (bytes(clash).length != 0) revert SkeletonTaken(clash);

        string memory near = _nearestWithin(name, 1);
        if (bytes(near).length != 0) revert TooSimilar(near);

        _payees[name] = Payee({owner: owner, verified: false, registeredAt: uint64(block.timestamp)});
        _bySkeleton[skeleton] = name;
        _primaryName[owner] = name;
        _names.push(name);
        emit NameRegistered(name, owner);
    }

    /// @notice The name owner gives the name up; it becomes registrable again.
    function revoke(string calldata name) external {
        Payee memory p = _payees[name];
        if (p.owner == address(0)) revert NotFound();
        if (p.owner != msg.sender && owner() != msg.sender) revert NotNameOwner();
        delete _bySkeleton[_skeleton(name)];
        if (keccak256(bytes(_primaryName[p.owner])) == keccak256(bytes(name))) {
            delete _primaryName[p.owner];
        }
        delete _payees[name];
        _removeName(name);
        emit NameRevoked(name, p.owner);
    }

    /// @notice Admin marks a payee verified after an off-chain check (business
    ///         registry, domain ownership, prior payment history, ...).
    function setVerified(string calldata name, bool verified) external onlyOwner {
        if (_payees[name].owner == address(0)) revert NotFound();
        _payees[name].verified = verified;
        emit VerifiedChanged(name, verified);
    }

    /// @notice Resolve a name: the address to pay, whether it is verified, and
    ///         whether the name exists at all. Paying an unknown name must fail.
    function resolve(string calldata name)
        external
        view
        returns (address payee, bool verified, bool exists)
    {
        Payee memory p = _payees[name];
        return (p.owner, p.verified, p.owner != address(0));
    }

    function ownerOf(string calldata name) external view returns (address) {
        return _payees[name].owner;
    }

    function isVerified(string calldata name) external view returns (bool) {
        return _payees[name].verified;
    }

    function primaryNameOf(address owner_) external view returns (string memory) {
        return _primaryName[owner_];
    }

    function nameCount() external view returns (uint256) {
        return _names.length;
    }

    function nameAt(uint256 i) external view returns (string memory) {
        return _names[i];
    }

    /// @notice Closest registered names to `name` within edit distance 2.
    ///         The UI calls this before paying so it can warn "did you mean X?"
    ///         instead of letting the user send to a look-alike address.
    function suggest(string calldata name) external view returns (string[] memory) {
        uint256 count;
        string[] memory tmp = new string[](_names.length);
        for (uint256 i; i < _names.length; i++) {
            if (_levenshteinWithin(bytes(name), bytes(_names[i]), 2)) {
                tmp[count++] = _names[i];
            }
        }
        string[] memory out = new string[](count);
        for (uint256 j; j < count; j++) out[j] = tmp[j];
        return out;
    }

    // ---- internal ----

    function _recoverRegisterSigner(
        string calldata name,
        address owner,
        uint256 nonce,
        bytes calldata signature
    ) internal view returns (address) {
        bytes32 structHash = keccak256(
            abi.encode(REGISTER_TYPEHASH, keccak256(bytes(name)), owner, nonce)
        );
        (address signer,,) = ECDSA.tryRecover(_hashTypedDataV4(structHash), signature);
        return signer;
    }

    function _validName(string memory name) internal pure returns (bool) {
        bytes memory b = bytes(name);
        if (b.length < 3 || b.length > 32) return false;
        for (uint256 i; i < b.length; i++) {
            bytes1 c = b[i];
            bool ok = (c >= "a" && c <= "z") || (c >= "0" && c <= "9") || c == "-" || c == "_";
            if (!ok) return false;
        }
        // No leading/trailing separator, no doubled separator.
        if (b[0] == "-" || b[0] == "_") return false;
        if (b[b.length - 1] == "-" || b[b.length - 1] == "_") return false;
        for (uint256 i = 1; i < b.length; i++) {
            bool sep = b[i] == "-" || b[i] == "_";
            bool prevSep = b[i - 1] == "-" || b[i - 1] == "_";
            if (sep && prevSep) return false;
        }
        return true;
    }

    /// @notice Skeleton: lowercase alphanumeric characters only. Separators and
    ///         case are stripped, so "Acme-Pay", "acme_pay" and "acmepay" collide.
    function _skeleton(string memory name) internal pure returns (string memory) {
        bytes memory b = bytes(name);
        bytes memory out = new bytes(b.length);
        uint256 n;
        for (uint256 i; i < b.length; i++) {
            bytes1 c = b[i];
            if (c >= "A" && c <= "Z") {
                out[n++] = bytes1(uint8(c) + 32);
            } else if (c != "-" && c != "_") {
                out[n++] = c;
            }
        }
        bytes memory trimmed = new bytes(n);
        for (uint256 j; j < n; j++) trimmed[j] = out[j];
        return string(trimmed);
    }

    function _nearestWithin(string memory name, uint256 maxDist)
        internal
        view
        returns (string memory)
    {
        for (uint256 i; i < _names.length; i++) {
            if (_levenshteinWithin(bytes(name), bytes(_names[i]), maxDist)) {
                return _names[i];
            }
        }
        return "";
    }

    /// @notice Levenshtein distance with early abort once the distance provably
    ///         exceeds `maxDist`. Memory-light: two rolling rows.
    function _levenshteinWithin(bytes memory a, bytes memory b, uint256 maxDist)
        internal
        pure
        returns (bool)
    {
        uint256 la = a.length;
        uint256 lb = b.length;
        if (la > lb) {
            if (la - lb > maxDist) return false;
        } else if (lb - la > maxDist) {
            return false;
        }
        uint256[] memory prev = new uint256[](lb + 1);
        uint256[] memory cur = new uint256[](lb + 1);
        for (uint256 j; j <= lb; j++) prev[j] = j;
        for (uint256 i = 1; i <= la; i++) {
            cur[0] = i;
            uint256 rowMin = cur[0];
            for (uint256 j = 1; j <= lb; j++) {
                uint256 cost = a[i - 1] == b[j - 1] ? 0 : 1;
                uint256 del = prev[j] + 1;
                uint256 ins = cur[j - 1] + 1;
                uint256 sub = prev[j - 1] + cost;
                uint256 m = del < ins ? del : ins;
                m = m < sub ? m : sub;
                cur[j] = m;
                if (m < rowMin) rowMin = m;
            }
            if (rowMin > maxDist) return false;
            (prev, cur) = (cur, prev);
        }
        return prev[lb] <= maxDist;
    }

    function _removeName(string calldata name) internal {
        bytes32 h = keccak256(bytes(name));
        for (uint256 i; i < _names.length; i++) {
            if (keccak256(bytes(_names[i])) == h) {
                _names[i] = _names[_names.length - 1];
                _names.pop();
                return;
            }
        }
    }
}
