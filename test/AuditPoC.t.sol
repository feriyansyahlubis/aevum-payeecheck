// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";
import {PayeeRegistry} from "../src/PayeeRegistry.sol";
import {PayeeGuardCheckout} from "../src/PayeeGuardCheckout.sol";
import {MockUSD8} from "../src/mocks/MockUSD8.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

/// @notice Audit PoC tests (web3-bug-hunt, 7 Des 2026).
///         Each test is written in its FIXED-form: it asserts the secure
///         behaviour. Run against the pre-fix code it must FAIL (RED) —
///         that failure IS the proof the bug exists. After the fix it must
///         PASS (GREEN). See SKILL-APPLICATION.md for the Gate verdicts.
contract AuditPoCTest is Test {
    PayeeRegistry registry;
    PayeeGuardCheckout checkout;
    MockUSD8 token;

    uint256 alicePk = 0xA11CE;
    address alice;
    uint256 bobPk = 0xB0B;
    address bob;
    uint256 carolPk = 0xCA901;
    address carol;
    uint256 attackerPk = 0xBAD;
    address attacker;

    bytes32 constant EIP712_DOMAIN_TYPEHASH =
        keccak256("EIP712Domain(string name,string version,uint256 chainId,address verifyingContract)");

    function setUp() public {
        token = new MockUSD8();
        registry = new PayeeRegistry();
        checkout = new PayeeGuardCheckout(IERC20(address(token)), registry, 100e6, 500e6);
        alice = vm.addr(alicePk);
        bob = vm.addr(bobPk);
        carol = vm.addr(carolPk);
        attacker = vm.addr(attackerPk);

        token.mint(alice, 1_000e6);
        token.mint(carol, 1_000e6);
        vm.prank(alice);
        token.approve(address(checkout), type(uint256).max);
        vm.prank(carol);
        token.approve(address(checkout), type(uint256).max);

        registry.register("bob-shop", bob, _signRegister(bobPk, "bob-shop", bob));
        registry.register("carol-cafe", carol, _signRegister(carolPk, "carol-cafe", carol));
        registry.register("attacker-shop", attacker, _signRegister(attackerPk, "attacker-shop", attacker));
    }

    function _signRegister(uint256 pk, string memory name, address owner) internal view returns (bytes memory) {
        bytes32 domainSeparator = keccak256(
            abi.encode(
                EIP712_DOMAIN_TYPEHASH,
                keccak256(bytes("PayeeRegistry")),
                keccak256(bytes("1")),
                block.chainid,
                address(registry)
            )
        );
        bytes32 structHash =
            keccak256(abi.encode(registry.REGISTER_TYPEHASH(), keccak256(bytes(name)), owner, registry.nonces(owner)));
        bytes32 digest = keccak256(abi.encodePacked("\x19\x01", domainSeparator, structHash));
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(pk, digest);
        return abi.encodePacked(r, s, v);
    }

    function _signReceive(
        uint256 pk,
        address from,
        address to,
        uint256 value,
        uint256 validAfter,
        uint256 validBefore,
        bytes32 nonce
    ) internal view returns (uint8 v, bytes32 r, bytes32 s) {
        bytes32 structHash = keccak256(
            abi.encode(
                token.RECEIVE_WITH_AUTHORIZATION_TYPEHASH(),
                from,
                to,
                value,
                validAfter,
                validBefore,
                nonce
            )
        );
        bytes32 digest =
            keccak256(abi.encodePacked("\x19\x01", token.DOMAIN_SEPARATOR(), structHash));
        (v, r, s) = vm.sign(pk, digest);
    }

    /// @notice AUDIT-A (High): a malicious relayer / mempool front-runner
    ///         substitutes the payee name on a gasless payment. The EIP-3009
    ///         signature does not commit to the name, so the substituted call
    ///         must REVERT after the fix. Pre-fix it succeeds and the funds
    ///         end up releasable to the attacker after 24h.
    function test_auditA_gaslessPayeeSubstitutionReverts() public {
        bytes32 paymentId = keccak256("audit-a-1");
        // Alice signs intending to pay "bob-shop" (25 tUSD8).
        bytes32 nonce = checkout.authorizationNonce(alice, bob, paymentId);
        (uint8 v, bytes32 r, bytes32 s) = _signReceive(
            alicePk, alice, address(checkout), 25e6, 0, block.timestamp + 1 hours, nonce
        );
        // The "relayer" (attacker) submits the SAME signature but swaps the
        // name to its own shop. This must revert after the fix.
        vm.prank(attacker);
        vm.expectRevert();
        checkout.payByNameWithAuthorization(
            "attacker-shop", alice, 25e6, paymentId, 0, block.timestamp + 1 hours, v, r, s
        );
        // And the legitimate payment (correct name, same signature) still works.
        vm.prank(attacker);
        checkout.payByNameWithAuthorization(
            "bob-shop", alice, 25e6, paymentId, 0, block.timestamp + 1 hours, v, r, s
        );
        assertEq(token.balanceOf(address(checkout)), 25e6); // escrowed, first pay
        assertEq(token.balanceOf(attacker), 0);
    }

    /// @notice AUDIT-B (Low): paymentId uniqueness is per payer (as the
    ///         docstring promises), not global. Two different payers must be
    ///         able to use the same paymentId.
    function test_auditB_samePaymentIdDifferentPayers() public {
        checkout.setAllowlisted(bob, true);
        vm.prank(alice);
        checkout.payByName("bob-shop", 10e6, keccak256("shared-id"));
        // Carol (different payer) uses the same paymentId — must NOT revert.
        vm.prank(carol);
        checkout.payByName("bob-shop", 10e6, keccak256("shared-id"));
        assertEq(token.balanceOf(bob), 20e6);
        // Same payer reusing it still reverts.
        vm.prank(alice);
        vm.expectRevert(
            abi.encodeWithSelector(
                PayeeGuardCheckout.PaymentAlreadyUsed.selector, keccak256("shared-id")
            )
        );
        checkout.payByName("bob-shop", 10e6, keccak256("shared-id"));
    }

    /// @notice AUDIT-C (Low): refunding a held escrow returns the daily-cap
    ///         budget — spentToday must be decremented, otherwise a payer who
    ///         refunds is locked out of their own cap for the rest of the day.
    function test_auditC_refundRestoresDailyCap() public {
        // Alice pays 5x 100 = 500 (daily cap), all escrowed (bob new payee).
        bytes32[5] memory ids;
        for (uint256 i; i < 5; i++) {
            ids[i] = keccak256(abi.encode("audit-c", i));
            vm.prank(alice);
            checkout.payByName("bob-shop", 100e6, ids[i]);
        }
        assertEq(checkout.spentToday(alice, block.timestamp / 1 days), 500e6);
        // Refund all five escrows.
        for (uint256 i; i < 5; i++) {
            bytes32 escrowId = checkout.escrowIdFor(alice, bob, ids[i]);
            vm.prank(alice);
            checkout.refundEscrow(escrowId);
        }
        assertEq(token.balanceOf(alice), 1_000e6);
        assertEq(checkout.spentToday(alice, block.timestamp / 1 days), 0);
        // Alice can pay again today — before the fix this reverts
        // ExceedsDailyCap even though every cent was refunded.
        checkout.setAllowlisted(carol, true);
        vm.prank(alice);
        checkout.payByName("carol-cafe", 10e6, keccak256("audit-c-after"));
        // Carol started with 1_000e6 in setUp; the 10e6 payment settles instantly
        // (allowlisted) on top of it.
        assertEq(token.balanceOf(carol), 1_010e6);
    }

    /// @notice AUDIT-D (Medium): after a name is revoked, replaying the
    ///         ORIGINAL (publicly visible) register signature must NOT
    ///         re-list the name. Only a fresh signature from the owner —
    ///         with the current nonce — may register again.
    function test_auditD_revokedNameCannotBeReplayed() public {
        bytes memory sig = _signRegister(alicePk, "replay-shop", alice);
        registry.register("replay-shop", alice, sig);
        vm.prank(alice);
        registry.revoke("replay-shop");
        (, , bool exists) = registry.resolve("replay-shop");
        assertFalse(exists);
        // Attacker replays Alice's old, on-chain-visible signature.
        vm.expectRevert(PayeeRegistry.BadSignature.selector);
        registry.register("replay-shop", alice, sig);
    }
}
