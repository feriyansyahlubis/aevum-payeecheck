// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";
import {PayeeRegistry} from "../src/PayeeRegistry.sol";

contract PayeeRegistryTest is Test {
    PayeeRegistry registry;
    uint256 alicePk = 0xA11CE;
    address alice;
    uint256 bobPk = 0xB0B;
    address bob;

    bytes32 constant EIP712_DOMAIN_TYPEHASH =
        keccak256("EIP712Domain(string name,string version,uint256 chainId,address verifyingContract)");

    function setUp() public {
        registry = new PayeeRegistry();
        alice = vm.addr(alicePk);
        bob = vm.addr(bobPk);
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
        bytes32 structHash = keccak256(
            abi.encode(registry.REGISTER_TYPEHASH(), keccak256(bytes(name)), owner, registry.nonces(owner))
        );
        bytes32 digest = keccak256(abi.encodePacked("\x19\x01", domainSeparator, structHash));
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(pk, digest);
        return abi.encodePacked(r, s, v);
    }

    function test_registerAndResolve() public {
        registry.register("acme-pay", alice, _signRegister(alicePk, "acme-pay", alice));
        (address payee, bool verified, bool exists) = registry.resolve("acme-pay");
        assertEq(payee, alice);
        assertFalse(verified);
        assertTrue(exists);
        assertEq(registry.primaryNameOf(alice), "acme-pay");
    }

    function test_registerRejectsWrongSigner() public {
        // Bob signs, but the claimed owner is Alice.
        bytes memory sig = _signRegister(bobPk, "acme-pay", alice);
        vm.expectRevert(PayeeRegistry.BadSignature.selector);
        registry.register("acme-pay", alice, sig);
    }

    function test_registerRejectsBadName() public {
        // NOTE: signatures are computed BEFORE vm.expectRevert — the cheatcode
        // call inside _signRegister would otherwise consume the expectation.
        bytes memory sigUpper = _signRegister(alicePk, "ACME", alice);
        bytes memory sigShort = _signRegister(alicePk, "ab", alice);
        bytes memory sigLead = _signRegister(alicePk, "-acme", alice);
        bytes memory sigDouble = _signRegister(alicePk, "acme--pay", alice);
        vm.expectRevert(PayeeRegistry.InvalidName.selector);
        registry.register("ACME", alice, sigUpper);
        vm.expectRevert(PayeeRegistry.InvalidName.selector);
        registry.register("ab", alice, sigShort);
        vm.expectRevert(PayeeRegistry.InvalidName.selector);
        registry.register("-acme", alice, sigLead);
        vm.expectRevert(PayeeRegistry.InvalidName.selector);
        registry.register("acme--pay", alice, sigDouble);
    }

    function test_registerRejectsDuplicateName() public {
        registry.register("acme-pay", alice, _signRegister(alicePk, "acme-pay", alice));
        bytes memory sig = _signRegister(bobPk, "acme-pay", bob);
        vm.expectRevert(PayeeRegistry.NameTaken.selector);
        registry.register("acme-pay", bob, sig);
    }

    function test_registerRejectsSkeletonCollision() public {
        registry.register("acme-pay", alice, _signRegister(alicePk, "acme-pay", alice));
        // Only separators/case differ -> same skeleton.
        bytes memory sig = _signRegister(bobPk, "acme_pay", bob);
        vm.expectRevert(
            abi.encodeWithSelector(PayeeRegistry.SkeletonTaken.selector, "acme-pay")
        );
        registry.register("acme_pay", bob, sig);
    }

    function test_registerRejectsDistanceOneTypo() public {
        registry.register("acme-pay", alice, _signRegister(alicePk, "acme-pay", alice));
        bytes memory sigTypo = _signRegister(bobPk, "acme-poy", bob);
        bytes memory sigShort = _signRegister(bobPk, "acme-pa", bob);
        vm.expectRevert(
            abi.encodeWithSelector(PayeeRegistry.TooSimilar.selector, "acme-pay")
        );
        registry.register("acme-poy", bob, sigTypo);
        vm.expectRevert(
            abi.encodeWithSelector(PayeeRegistry.TooSimilar.selector, "acme-pay")
        );
        registry.register("acme-pa", bob, sigShort);
    }

    function test_registerAllowsDistantName() public {
        registry.register("acme-pay", alice, _signRegister(alicePk, "acme-pay", alice));
        registry.register("acme-corp", bob, _signRegister(bobPk, "acme-corp", bob));
        assertEq(registry.ownerOf("acme-corp"), bob);
    }

    function test_suggestFindsNearMisses() public {
        registry.register("acme-pay", alice, _signRegister(alicePk, "acme-pay", alice));
        string[] memory hits = registry.suggest("acme-poy");
        assertEq(hits.length, 1);
        assertEq(hits[0], "acme-pay");
        assertEq(registry.suggest("totally-different").length, 0);
    }

    function test_revokeAndReregister() public {
        registry.register("acme-pay", alice, _signRegister(alicePk, "acme-pay", alice));
        vm.prank(alice);
        registry.revoke("acme-pay");
        (, , bool exists) = registry.resolve("acme-pay");
        assertFalse(exists);
        registry.register("acme-pay", bob, _signRegister(bobPk, "acme-pay", bob));
        assertEq(registry.ownerOf("acme-pay"), bob);
    }

    function test_revokeRejectsStranger() public {
        registry.register("acme-pay", alice, _signRegister(alicePk, "acme-pay", alice));
        vm.prank(bob);
        vm.expectRevert(PayeeRegistry.NotNameOwner.selector);
        registry.revoke("acme-pay");
    }

    function test_setVerifiedOnlyOwner() public {
        registry.register("acme-pay", alice, _signRegister(alicePk, "acme-pay", alice));
        vm.prank(alice);
        vm.expectRevert();
        registry.setVerified("acme-pay", true);
        registry.setVerified("acme-pay", true);
        assertTrue(registry.isVerified("acme-pay"));
    }
}
