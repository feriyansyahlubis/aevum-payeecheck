// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";
import {PayeeRegistry} from "../src/PayeeRegistry.sol";
import {PayeeGuardCheckout} from "../src/PayeeGuardCheckout.sol";
import {MockUSD8} from "../src/mocks/MockUSD8.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

/// @notice End-to-end: the exact demo flow from DEMO.md, as a test.
///         register name -> check name -> first pay (escrow) -> release ->
///         second pay (instant) -> gasless pay -> typo attack blocked.
contract EndToEndTest is Test {
    PayeeRegistry registry;
    PayeeGuardCheckout checkout;
    MockUSD8 token;

    uint256 payerPk = 0xBEEF;
    address payer;
    uint256 merchantPk = 0xCAFE;
    address merchant;
    uint256 attackerPk = 0xBAD;
    address attacker;

    bytes32 constant EIP712_DOMAIN_TYPEHASH =
        keccak256("EIP712Domain(string name,string version,uint256 chainId,address verifyingContract)");

    function setUp() public {
        token = new MockUSD8();
        registry = new PayeeRegistry();
        checkout = new PayeeGuardCheckout(IERC20(address(token)), registry, 100e6, 500e6);
        payer = vm.addr(payerPk);
        merchant = vm.addr(merchantPk);
        attacker = vm.addr(attackerPk);
        token.mint(payer, 1_000e6);
        vm.prank(payer);
        token.approve(address(checkout), type(uint256).max);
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

    function test_demoFlow() public {
        // 1. Merchant registers "kopi-senja" (signed by the merchant itself).
        registry.register("kopi-senja", merchant, _signRegister(merchantPk, "kopi-senja", merchant));
        (address resolved,, bool exists) = registry.resolve("kopi-senja");
        assertTrue(exists);
        assertEq(resolved, merchant);

        // 2. Typo attack: attacker tries to squat "kopi_senja" (separator swap)
        //    and "kopi-senjx" (one letter off). Both must fail.
        //    (Signatures precomputed: a cheatcode call would consume expectRevert.)
        bytes memory sigSquat = _signRegister(attackerPk, "kopi_senja", attacker);
        bytes memory sigTypo = _signRegister(attackerPk, "kopi-senjx", attacker);
        vm.expectRevert(
            abi.encodeWithSelector(PayeeRegistry.SkeletonTaken.selector, "kopi-senja")
        );
        registry.register("kopi_senja", attacker, sigSquat);
        vm.expectRevert(
            abi.encodeWithSelector(PayeeRegistry.TooSimilar.selector, "kopi-senja")
        );
        registry.register("kopi-senjx", attacker, sigTypo);

        // 3. Payer mistypes the name: payment reverts AND the UI hint exists.
        vm.prank(payer);
        vm.expectRevert(abi.encodeWithSelector(PayeeGuardCheckout.UnknownPayee.selector, "kopi_senja"));
        checkout.payByName("kopi_senja", 12e6, keccak256("order-1"));
        string[] memory hints = registry.suggest("kopi_senja");
        assertEq(hints.length, 1);
        assertEq(hints[0], "kopi-senja");

        // 4. First payment to a new payee: held in escrow, merchant gets nothing yet.
        vm.prank(payer);
        checkout.payByName("kopi-senja", 12e6, keccak256("order-1"));
        assertEq(token.balanceOf(merchant), 0);
        assertEq(token.balanceOf(address(checkout)), 12e6);

        // 5. Payer confirms the payee is correct -> release.
        bytes32 escrowId = checkout.escrowIdFor(payer, merchant, keccak256("order-1"));
        vm.prank(payer);
        checkout.releaseEscrow(escrowId);
        assertEq(token.balanceOf(merchant), 12e6);

        // 6. Second payment settles instantly (payee is now known to this payer).
        vm.prank(payer);
        checkout.payByName("kopi-senja", 8e6, keccak256("order-2"));
        assertEq(token.balanceOf(merchant), 20e6);

        // 7. Gasless payment: payer signs EIP-3009, relayer submits, payer pays no gas.
        bytes32 paymentId = keccak256("order-3");
        bytes32 nonce = checkout.authorizationNonce(payer, merchant, paymentId);
        bytes32 structHash = keccak256(
            abi.encode(
                token.RECEIVE_WITH_AUTHORIZATION_TYPEHASH(),
                payer,
                address(checkout),
                5e6,
                0,
                block.timestamp + 1 hours,
                nonce
            )
        );
        bytes32 digest =
            keccak256(abi.encodePacked("\x19\x01", token.DOMAIN_SEPARATOR(), structHash));
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(payerPk, digest);
        vm.prank(attacker); // anyone can relay
        checkout.payByNameWithAuthorization(
            "kopi-senja", payer, 5e6, paymentId, 0, block.timestamp + 1 hours, v, r, s
        );
        assertEq(token.balanceOf(merchant), 25e6);
        assertEq(token.balanceOf(payer), 1_000e6 - 12e6 - 8e6 - 5e6);
    }

    function test_refundFlow() public {
        registry.register("kopi-senja", merchant, _signRegister(merchantPk, "kopi-senja", merchant));
        vm.prank(payer);
        checkout.payByName("kopi-senja", 12e6, keccak256("order-1"));
        // Payer realises it was the wrong merchant after all -> refund.
        bytes32 escrowId = checkout.escrowIdFor(payer, merchant, keccak256("order-1"));
        vm.prank(payer);
        checkout.refundEscrow(escrowId);
        assertEq(token.balanceOf(payer), 1_000e6);
        assertEq(token.balanceOf(merchant), 0);
    }
}
