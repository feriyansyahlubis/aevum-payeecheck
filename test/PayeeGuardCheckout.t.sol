// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";
import {PayeeRegistry} from "../src/PayeeRegistry.sol";
import {PayeeGuardCheckout} from "../src/PayeeGuardCheckout.sol";
import {MockUSD8} from "../src/mocks/MockUSD8.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

contract PayeeGuardCheckoutTest is Test {
    PayeeRegistry registry;
    PayeeGuardCheckout checkout;
    MockUSD8 token;

    uint256 alicePk = 0xA11CE;
    address alice;
    uint256 bobPk = 0xB0B;
    address bob;
    uint256 carolPk = 0xCA901;
    address carol;

    bytes32 constant EIP712_DOMAIN_TYPEHASH =
        keccak256("EIP712Domain(string name,string version,uint256 chainId,address verifyingContract)");

    function setUp() public {
        token = new MockUSD8();
        registry = new PayeeRegistry();
        checkout = new PayeeGuardCheckout(IERC20(address(token)), registry, 100e6, 500e6);
        alice = vm.addr(alicePk);
        bob = vm.addr(bobPk);
        carol = vm.addr(carolPk);

        token.mint(alice, 1_000e6);
        // NOTE: bob/carol get no starting balance on purpose — payee balances
        // in the assertions below must come only from payments.
        vm.prank(alice);
        token.approve(address(checkout), type(uint256).max);

        registry.register("bob-shop", bob, _signRegister(bobPk, "bob-shop", bob));
        registry.register("carol-cafe", carol, _signRegister(carolPk, "carol-cafe", carol));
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

    function test_payUnknownNameReverts() public {
        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(PayeeGuardCheckout.UnknownPayee.selector, "bob_sho"));
        checkout.payByName("bob_sho", 10e6, keccak256("p1"));
    }

    function test_firstPaymentToNewPayeeGoesToEscrow() public {
        vm.prank(alice);
        checkout.payByName("bob-shop", 10e6, keccak256("p1"));
        assertEq(token.balanceOf(address(checkout)), 10e6);
        assertEq(token.balanceOf(bob), 0);
        bytes32 escrowId = checkout.escrowIdFor(alice, bob, keccak256("p1"));
        (address payer, address payee, uint256 amount,,, PayeeGuardCheckout.EscrowStatus status) =
            checkout.escrows(escrowId);
        assertEq(payer, alice);
        assertEq(payee, bob);
        assertEq(amount, 10e6);
        assertTrue(status == PayeeGuardCheckout.EscrowStatus.Held);
    }

    function test_escrowReleasePaysPayeeAndMarksKnown() public {
        vm.prank(alice);
        checkout.payByName("bob-shop", 10e6, keccak256("p1"));
        bytes32 escrowId = checkout.escrowIdFor(alice, bob, keccak256("p1"));
        vm.prank(alice);
        checkout.releaseEscrow(escrowId);
        assertEq(token.balanceOf(bob), 10e6);
        assertTrue(checkout.hasPaidBefore(alice, bob));
        // Second payment now settles instantly.
        vm.prank(alice);
        checkout.payByName("bob-shop", 5e6, keccak256("p2"));
        assertEq(token.balanceOf(bob), 15e6);
    }

    function test_escrowRefundReturnsToPayer() public {
        vm.prank(alice);
        checkout.payByName("bob-shop", 10e6, keccak256("p1"));
        bytes32 escrowId = checkout.escrowIdFor(alice, bob, keccak256("p1"));
        vm.prank(alice);
        checkout.refundEscrow(escrowId);
        assertEq(token.balanceOf(alice), 1_000e6);
        assertEq(token.balanceOf(address(checkout)), 0);
    }

    function test_escrowReleaseOnlyByPayer() public {
        vm.prank(alice);
        checkout.payByName("bob-shop", 10e6, keccak256("p1"));
        bytes32 escrowId = checkout.escrowIdFor(alice, bob, keccak256("p1"));
        vm.prank(bob);
        vm.expectRevert(PayeeGuardCheckout.NotEscrowPayer.selector);
        checkout.releaseEscrow(escrowId);
    }

    function test_escrowAutoReleaseAfterHold() public {
        vm.prank(alice);
        checkout.payByName("bob-shop", 10e6, keccak256("p1"));
        bytes32 escrowId = checkout.escrowIdFor(alice, bob, keccak256("p1"));
        vm.warp(block.timestamp + 24 hours + 1);
        // Anyone (here: the payee) can trigger release after the hold.
        vm.prank(bob);
        checkout.releaseEscrowAfterHold(escrowId);
        assertEq(token.balanceOf(bob), 10e6);
    }

    function test_escrowHoldNotExpired() public {
        vm.prank(alice);
        checkout.payByName("bob-shop", 10e6, keccak256("p1"));
        bytes32 escrowId = checkout.escrowIdFor(alice, bob, keccak256("p1"));
        vm.expectRevert(PayeeGuardCheckout.HoldNotExpired.selector);
        checkout.releaseEscrowAfterHold(escrowId);
    }

    function test_allowlistedPayeeSettlesInstantly() public {
        checkout.setAllowlisted(bob, true);
        vm.prank(alice);
        checkout.payByName("bob-shop", 10e6, keccak256("p1"));
        assertEq(token.balanceOf(bob), 10e6);
        assertEq(token.balanceOf(address(checkout)), 0);
    }

    function test_perTxCapEnforced() public {
        vm.prank(alice);
        vm.expectRevert(
            abi.encodeWithSelector(PayeeGuardCheckout.ExceedsPerTxCap.selector, 101e6, 100e6)
        );
        checkout.payByName("bob-shop", 101e6, keccak256("p1"));
    }

    function test_dailyCapEnforced() public {
        checkout.setAllowlisted(bob, true);
        checkout.setAllowlisted(carol, true);
        // 100 + 100 + 100 + 100 + 100 = 500 hits the cap exactly; next tx fails.
        for (uint256 i; i < 5; i++) {
            vm.prank(alice);
            checkout.payByName("bob-shop", 100e6, keccak256(abi.encode("p", i)));
        }
        vm.prank(alice);
        vm.expectRevert(
            abi.encodeWithSelector(PayeeGuardCheckout.ExceedsDailyCap.selector, 510e6, 500e6)
        );
        checkout.payByName("carol-cafe", 10e6, keccak256("p6"));
    }

    function test_paymentIdCannotBeReused() public {
        vm.prank(alice);
        checkout.payByName("bob-shop", 10e6, keccak256("p1"));
        vm.prank(alice);
        vm.expectRevert(
            abi.encodeWithSelector(
                PayeeGuardCheckout.PaymentAlreadyUsed.selector, keccak256("p1")
            )
        );
        checkout.payByName("bob-shop", 10e6, keccak256("p1"));
    }

    function test_gaslessPayToAllowlistedPayee() public {
        checkout.setAllowlisted(bob, true);
        bytes32 paymentId = keccak256("gasless-1");
        bytes32 nonce = checkout.authorizationNonce(alice, bob, paymentId);
        (uint8 v, bytes32 r, bytes32 s) = _signReceive(
            alicePk, alice, address(checkout), 25e6, 0, block.timestamp + 1 hours, nonce
        );
        // Submitted by a stranger (the relayer) — Alice pays no gas.
        vm.prank(carol);
        checkout.payByNameWithAuthorization(
            "bob-shop", alice, 25e6, paymentId, 0, block.timestamp + 1 hours, v, r, s
        );
        assertEq(token.balanceOf(bob), 25e6);
        assertEq(token.balanceOf(alice), 975e6);
    }

    function test_gaslessPayFirstTimeGoesToEscrow() public {
        bytes32 paymentId = keccak256("gasless-2");
        bytes32 nonce = checkout.authorizationNonce(alice, carol, paymentId);
        (uint8 v, bytes32 r, bytes32 s) = _signReceive(
            alicePk, alice, address(checkout), 25e6, 0, block.timestamp + 1 hours, nonce
        );
        vm.prank(carol);
        checkout.payByNameWithAuthorization(
            "carol-cafe", alice, 25e6, paymentId, 0, block.timestamp + 1 hours, v, r, s
        );
        assertEq(token.balanceOf(address(checkout)), 25e6);
        assertEq(token.balanceOf(carol), 0);
    }

    function test_gaslessReplayFails() public {
        checkout.setAllowlisted(bob, true);
        bytes32 paymentId = keccak256("gasless-3");
        bytes32 nonce = checkout.authorizationNonce(alice, bob, paymentId);
        (uint8 v, bytes32 r, bytes32 s) = _signReceive(
            alicePk, alice, address(checkout), 25e6, 0, block.timestamp + 1 hours, nonce
        );
        vm.prank(carol);
        checkout.payByNameWithAuthorization(
            "bob-shop", alice, 25e6, paymentId, 0, block.timestamp + 1 hours, v, r, s
        );
        vm.prank(carol);
        vm.expectRevert(
            abi.encodeWithSelector(
                PayeeGuardCheckout.PaymentAlreadyUsed.selector, paymentId
            )
        );
        checkout.payByNameWithAuthorization(
            "bob-shop", alice, 25e6, paymentId, 0, block.timestamp + 1 hours, v, r, s
        );
    }
}
