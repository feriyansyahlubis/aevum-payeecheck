// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";
import {PayeeRegistry} from "../src/PayeeRegistry.sol";
import {PayeeGuardCheckout} from "../src/PayeeGuardCheckout.sol";
import {MockUSD8} from "../src/mocks/MockUSD8.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

/// @notice Adversarial corpus for PayeeCheck (P1-1, 7 Des 2026).
///         *** UNVERIFIED DRAFT — written from the contract sources, NOT yet run. ***
///         DO NOT COMMIT until `forge test` passes on every test below.
///         Each test is an ATTACK: it asserts the attack FAILS (revert or
///         no-funds-moved) and the legitimate flow still works afterwards.
///         Cases already covered by the existing suites are NOT repeated here;
///         see ATTACK-TEST.md for the full map (existing vs new).
///         Naming: R* = registry attacks, C* = checkout attacks.
contract AdversarialTest is Test {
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
        vm.prank(alice);
        token.approve(address(checkout), type(uint256).max);

        registry.register("bob-shop", bob, _signRegister(bobPk, "bob-shop", bob));
        registry.register("carol-cafe", carol, _signRegister(carolPk, "carol-cafe", carol));
        registry.register("acme-pay", alice, _signRegister(alicePk, "acme-pay", alice));
    }

    // ---- signing helpers (same shapes as the existing suites) ----

    function _signRegister(uint256 pk, string memory name, address owner)
        internal
        view
        returns (bytes memory)
    {
        return _signRegisterFor(address(registry), pk, name, owner);
    }

    function _signRegisterFor(address reg, uint256 pk, string memory name, address owner)
        internal
        view
        returns (bytes memory)
    {
        PayeeRegistry r = PayeeRegistry(reg);
        bytes32 domainSeparator = keccak256(
            abi.encode(
                EIP712_DOMAIN_TYPEHASH,
                keccak256(bytes("PayeeRegistry")),
                keccak256(bytes("1")),
                block.chainid,
                reg
            )
        );
        bytes32 structHash =
            keccak256(abi.encode(r.REGISTER_TYPEHASH(), keccak256(bytes(name)), owner, r.nonces(owner)));
        bytes32 digest = keccak256(abi.encodePacked("\x19\x01", domainSeparator, structHash));
        (uint8 v, bytes32 sigR, bytes32 s) = vm.sign(pk, digest);
        return abi.encodePacked(sigR, s, v);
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
        bytes32 digest = keccak256(abi.encodePacked("\x19\x01", token.DOMAIN_SEPARATOR(), structHash));
        (v, r, s) = vm.sign(pk, digest);
    }

    function _gaslessPay(
        string memory name,
        address payee,
        uint256 amount,
        bytes32 paymentId,
        address submitter
    ) internal {
        bytes32 nonce = checkout.authorizationNonce(alice, payee, paymentId);
        (uint8 v, bytes32 r, bytes32 s) = _signReceive(
            alicePk, alice, address(checkout), amount, 0, block.timestamp + 1 hours, nonce
        );
        vm.prank(submitter);
        checkout.payByNameWithAuthorization(
            name, alice, amount, paymentId, 0, block.timestamp + 1 hours, v, r, s
        );
    }

    // ================= REGISTRY ATTACKS =================

    /// @notice R1: homoglyph-style digit swap ("acme-p4y", Levenshtein 1 from
    ///         "acme-pay") must be rejected as too similar.
    function test_adv_homoglyphDigitSwapRejected() public {
        bytes memory sig = _signRegister(attackerPk, "acme-p4y", attacker);
        vm.expectRevert(
            abi.encodeWithSelector(PayeeRegistry.TooSimilar.selector, "acme-pay")
        );
        registry.register("acme-p4y", attacker, sig);
    }

    /// @notice R2 (BOUNDARY — the existing suite never tests distance exactly 2:
    ///         test_registerAllowsDistanceTwo uses "acme-corp", which is in fact
    ///         distance 4 from "acme-pay", not 2). "acme-qaz" is exactly distance 2
    ///         (p->q, y->z): registration must SUCCEED, but suggest() must still
    ///         warn a payer who types the real name — the residual distance-2
    ///         lookalike risk, documented in SECURITY.md.
    function test_adv_distanceTwoRegistersButSuggestWarns() public {
        registry.register("acme-qaz", attacker, _signRegister(attackerPk, "acme-qaz", attacker));
        (address payee,, bool exists) = registry.resolve("acme-qaz");
        assertTrue(exists);
        assertEq(payee, attacker);
        string[] memory hits = registry.suggest("acme-pay");
        bool flagged;
        for (uint256 i; i < hits.length; i++) {
            if (keccak256(bytes(hits[i])) == keccak256(bytes("acme-qaz"))) flagged = true;
        }
        assertTrue(flagged, "distance-2 lookalike must appear in suggest()");
    }

    /// @notice R3: claiming a name for the zero address must fail.
    function test_adv_zeroAddressOwnerRejected() public {
        bytes memory sig = _signRegister(alicePk, "zero-shop", address(0));
        vm.expectRevert(PayeeRegistry.BadSignature.selector);
        registry.register("zero-shop", address(0), sig);
    }

    /// @notice R4: a signature made for a DIFFERENT registry contract (same
    ///         chain, same name/owner/nonce) must not register here — the EIP-712
    ///         domain separator binds the verifying contract.
    function test_adv_crossContractSignatureReplayRejected() public {
        PayeeRegistry other = new PayeeRegistry();
        bytes memory sig = _signRegisterFor(address(other), alicePk, "cross-shop", alice);
        vm.expectRevert(PayeeRegistry.BadSignature.selector);
        registry.register("cross-shop", alice, sig);
    }

    /// @notice R5: a signature for one name must not register a different name —
    ///         the signed struct commits to the name.
    function test_adv_signatureForOtherNameRejected() public {
        bytes memory sig = _signRegister(alicePk, "acme-pay", alice);
        vm.expectRevert(PayeeRegistry.BadSignature.selector);
        registry.register("acme-shop", alice, sig);
    }

    /// @notice R6 (BEHAVIOUR LOCK): one owner CAN hold two names; the latest
    ///         registration wins as primaryName. If this is ever considered a
    ///         bug, this test is the tripwire — change the contract AND this test.
    function test_adv_sameOwnerSecondNameBehavior() public {
        registry.register("alice-shop", alice, _signRegister(alicePk, "alice-shop", alice));
        registry.register("alice-cafe", alice, _signRegister(alicePk, "alice-cafe", alice));
        assertEq(registry.ownerOf("alice-shop"), alice);
        assertEq(registry.ownerOf("alice-cafe"), alice);
        assertEq(registry.primaryNameOf(alice), "alice-cafe");
        assertEq(registry.nameCount(), 5); // bob-shop, carol-cafe, acme-pay + 2
    }

    /// @notice R7: the admin (contract owner) can revoke ANY name. This is the
    ///         documented centralisation trust assumption — see SECURITY.md.
    function test_adv_adminCanRevokeAnyName() public {
        registry.revoke("bob-shop"); // called by the test contract = registry owner
        (, , bool exists) = registry.resolve("bob-shop");
        assertFalse(exists);
    }

    /// @notice R8: verifying an unknown name reverts; un-verifying works.
    function test_adv_setVerifiedUnknownRevertsAndUnverify() public {
        vm.expectRevert(PayeeRegistry.NotFound.selector);
        registry.setVerified("ghost-shop", true);
        registry.setVerified("bob-shop", true);
        assertTrue(registry.isVerified("bob-shop"));
        registry.setVerified("bob-shop", false);
        assertFalse(registry.isVerified("bob-shop"));
    }

    /// @notice R9: name-length boundaries — 3 chars OK, 33 chars invalid.
    function test_adv_nameLengthBoundaries() public {
        registry.register("abc", attacker, _signRegister(attackerPk, "abc", attacker));
        assertEq(registry.ownerOf("abc"), attacker);
        string memory longName = "abcde-fghij-klmno-pqrst-uvwxy-z12"; // 33 chars
        assertEq(bytes(longName).length, 33);
        bytes memory sig = _signRegister(attackerPk, longName, attacker);
        vm.expectRevert(PayeeRegistry.InvalidName.selector);
        registry.register(longName, attacker, sig);
    }

    /// @notice R10: after an ADMIN revoke, the old signature must not re-list
    ///         the name (same replay class as Audit-D, different revoker); a
    ///         FRESH signature with the new nonce must succeed.
    function test_adv_reregisterAfterAdminRevokeNeedsFreshSig() public {
        bytes memory oldSig = _signRegister(alicePk, "replay2-shop", alice);
        registry.register("replay2-shop", alice, oldSig);
        registry.revoke("replay2-shop"); // admin revoke
        vm.expectRevert(PayeeRegistry.BadSignature.selector);
        registry.register("replay2-shop", alice, oldSig);
        registry.register("replay2-shop", alice, _signRegister(alicePk, "replay2-shop", alice));
        assertEq(registry.ownerOf("replay2-shop"), alice);
    }

    // ================= CHECKOUT ATTACKS =================

    /// @notice C1: zero-amount payment reverts.
    function test_adv_zeroAmountReverts() public {
        vm.prank(alice);
        vm.expectRevert(PayeeGuardCheckout.ZeroAmount.selector);
        checkout.payByName("bob-shop", 0, keccak256("c1"));
    }

    /// @notice C2: the per-tx cap applies on the GASLESS path too.
    function test_adv_perTxCapOnGaslessPath() public {
        bytes32 paymentId = keccak256("c2");
        bytes32 nonce = checkout.authorizationNonce(alice, bob, paymentId);
        (uint8 v, bytes32 r, bytes32 s) = _signReceive(
            alicePk, alice, address(checkout), 101e6, 0, block.timestamp + 1 hours, nonce
        );
        vm.prank(attacker);
        vm.expectRevert(
            abi.encodeWithSelector(PayeeGuardCheckout.ExceedsPerTxCap.selector, 101e6, 100e6)
        );
        checkout.payByNameWithAuthorization(
            "bob-shop", alice, 101e6, paymentId, 0, block.timestamp + 1 hours, v, r, s
        );
    }

    /// @notice C3: the daily cap applies on the GASLESS path too (5 x 100 = 500,
    ///         then the 6th gasless payment reverts).
    function test_adv_dailyCapOnGaslessPath() public {
        checkout.setAllowlisted(bob, true);
        for (uint256 i; i < 5; i++) {
            _gaslessPay("bob-shop", bob, 100e6, keccak256(abi.encode("c3", i)), attacker);
        }
        assertEq(token.balanceOf(bob), 500e6);
        bytes32 paymentId = keccak256("c3-overflow");
        bytes32 nonce = checkout.authorizationNonce(alice, bob, paymentId);
        (uint8 v, bytes32 r, bytes32 s) = _signReceive(
            alicePk, alice, address(checkout), 10e6, 0, block.timestamp + 1 hours, nonce
        );
        vm.prank(attacker);
        vm.expectRevert(
            abi.encodeWithSelector(PayeeGuardCheckout.ExceedsDailyCap.selector, 510e6, 500e6)
        );
        checkout.payByNameWithAuthorization(
            "bob-shop", alice, 10e6, paymentId, 0, block.timestamp + 1 hours, v, r, s
        );
    }

    /// @notice C4: an EXPIRED EIP-3009 authorization must revert at the token.
    ///         DEPENDS on the token enforcing validBefore — the real tUSD8 does;
    ///         if MockUSD8 does not enforce validity windows this test FAILS
    ///         against the mock and must be run as a fork test vs real tUSD8
    ///         (see ATTACK-TEST.md, case C4).
    function test_adv_expiredGaslessAuthorizationReverts() public {
        checkout.setAllowlisted(bob, true);
        bytes32 paymentId = keccak256("c4");
        bytes32 nonce = checkout.authorizationNonce(alice, bob, paymentId);
        (uint8 v, bytes32 r, bytes32 s) = _signReceive(
            alicePk, alice, address(checkout), 25e6, 0, block.timestamp - 1, nonce
        );
        vm.prank(attacker);
        vm.expectRevert();
        checkout.payByNameWithAuthorization(
            "bob-shop", alice, 25e6, paymentId, 0, block.timestamp - 1, v, r, s
        );
        assertEq(token.balanceOf(bob), 0);
    }

    /// @notice C5: a gasless payment with a signature from the WRONG key
    ///         (bob signs for alice's funds) must revert; alice loses nothing.
    function test_adv_forgedGaslessSignatureReverts() public {
        checkout.setAllowlisted(bob, true);
        bytes32 paymentId = keccak256("c5");
        bytes32 nonce = checkout.authorizationNonce(alice, bob, paymentId);
        (uint8 v, bytes32 r, bytes32 s) = _signReceive(
            bobPk, alice, address(checkout), 25e6, 0, block.timestamp + 1 hours, nonce
        );
        vm.prank(attacker);
        vm.expectRevert();
        checkout.payByNameWithAuthorization(
            "bob-shop", alice, 25e6, paymentId, 0, block.timestamp + 1 hours, v, r, s
        );
        assertEq(token.balanceOf(alice), 1_000e6);
    }

    /// @notice C6: tampering with the signed amount (sign 25, submit 30) must
    ///         revert — the EIP-3009 signature commits to the value.
    function test_adv_tamperedGaslessAmountReverts() public {
        checkout.setAllowlisted(bob, true);
        bytes32 paymentId = keccak256("c6");
        bytes32 nonce = checkout.authorizationNonce(alice, bob, paymentId);
        (uint8 v, bytes32 r, bytes32 s) = _signReceive(
            alicePk, alice, address(checkout), 25e6, 0, block.timestamp + 1 hours, nonce
        );
        vm.prank(attacker);
        vm.expectRevert();
        checkout.payByNameWithAuthorization(
            "bob-shop", alice, 30e6, paymentId, 0, block.timestamp + 1 hours, v, r, s
        );
        assertEq(token.balanceOf(alice), 1_000e6);
    }

    /// @notice C7: the gasless nonce is bound to the RESOLVED payee. Signing
    ///         for bob but submitting carol's name (a different legitimate
    ///         payee, not the attacker's) must still revert.
    function test_adv_gaslessNonceBoundToPayee() public {
        bytes32 paymentId = keccak256("c7");
        bytes32 nonceBob = checkout.authorizationNonce(alice, bob, paymentId);
        (uint8 v, bytes32 r, bytes32 s) = _signReceive(
            alicePk, alice, address(checkout), 25e6, 0, block.timestamp + 1 hours, nonceBob
        );
        vm.prank(attacker);
        vm.expectRevert();
        checkout.payByNameWithAuthorization(
            "carol-cafe", alice, 25e6, paymentId, 0, block.timestamp + 1 hours, v, r, s
        );
        assertEq(token.balanceOf(carol), 0);
        assertEq(token.balanceOf(alice), 1_000e6);
    }

    /// @notice C8: escrow state machine — double release, refund-after-release
    ///         and unknown-escrow operations all revert; funds move exactly once.
    function test_adv_doubleReleaseAndRefundReverts() public {
        vm.prank(alice);
        checkout.payByName("bob-shop", 10e6, keccak256("c8"));
        bytes32 escrowId = checkout.escrowIdFor(alice, bob, keccak256("c8"));
        vm.prank(alice);
        checkout.releaseEscrow(escrowId);
        assertEq(token.balanceOf(bob), 10e6);
        vm.prank(alice);
        vm.expectRevert(
            abi.encodeWithSelector(PayeeGuardCheckout.EscrowNotHeld.selector, escrowId)
        );
        checkout.releaseEscrow(escrowId);
        vm.prank(alice);
        vm.expectRevert(
            abi.encodeWithSelector(PayeeGuardCheckout.EscrowNotHeld.selector, escrowId)
        );
        checkout.refundEscrow(escrowId);
        bytes32 ghost = keccak256("no-such-escrow");
        vm.prank(alice);
        vm.expectRevert(
            abi.encodeWithSelector(PayeeGuardCheckout.EscrowNotFound.selector, ghost)
        );
        checkout.releaseEscrow(ghost);
        vm.prank(alice);
        vm.expectRevert(
            abi.encodeWithSelector(PayeeGuardCheckout.EscrowNotFound.selector, ghost)
        );
        checkout.refundEscrow(ghost);
        assertEq(token.balanceOf(bob), 10e6); // paid exactly once
    }

    /// @notice C9: only the escrow's payer can refund it (payee cannot refund
    ///         to themselves, stranger cannot).
    function test_adv_nonPayerCannotRefund() public {
        vm.prank(alice);
        checkout.payByName("bob-shop", 10e6, keccak256("c9"));
        bytes32 escrowId = checkout.escrowIdFor(alice, bob, keccak256("c9"));
        vm.prank(bob);
        vm.expectRevert(PayeeGuardCheckout.NotEscrowPayer.selector);
        checkout.refundEscrow(escrowId);
        vm.prank(attacker);
        vm.expectRevert(PayeeGuardCheckout.NotEscrowPayer.selector);
        checkout.refundEscrow(escrowId);
        assertEq(token.balanceOf(address(checkout)), 10e6); // still held
    }

    /// @notice C10: the daily cap resets on the next UTC day.
    function test_adv_dailyCapResetsNextDay() public {
        checkout.setAllowlisted(bob, true);
        for (uint256 i; i < 5; i++) {
            vm.prank(alice);
            checkout.payByName("bob-shop", 100e6, keccak256(abi.encode("c10", i)));
        }
        vm.prank(alice);
        vm.expectRevert(
            abi.encodeWithSelector(PayeeGuardCheckout.ExceedsDailyCap.selector, 510e6, 500e6)
        );
        checkout.payByName("bob-shop", 10e6, keccak256("c10-overflow"));
        vm.warp(block.timestamp + 1 days);
        vm.prank(alice);
        checkout.payByName("bob-shop", 10e6, keccak256("c10-next-day"));
        assertEq(token.balanceOf(bob), 510e6);
    }

    /// @notice C11: REENTRANCY on release. A malicious token that calls back
    ///         into releaseEscrow mid-transfer must be blocked by NonReentrant:
    ///         the release reverts, the escrow stays Held, no double-spend.
    ///         Once the token is disarmed the same release succeeds.
    function test_adv_reentrancyOnReleaseBlocked() public {
        EvilReentrantToken evil = new EvilReentrantToken();
        PayeeRegistry reg2 = new PayeeRegistry();
        PayeeGuardCheckout chk2 =
            new PayeeGuardCheckout(IERC20(address(evil)), reg2, 100e6, 500e6);
        reg2.register("bob-shop", bob, _signRegisterFor(address(reg2), bobPk, "bob-shop", bob));
        evil.mint(alice, 1_000e6);
        vm.prank(alice);
        evil.approve(address(chk2), type(uint256).max);
        vm.prank(alice);
        chk2.payByName("bob-shop", 10e6, keccak256("c11"));
        bytes32 escrowId = chk2.escrowIdFor(alice, bob, keccak256("c11"));
        evil.armRelease(chk2, escrowId);
        vm.prank(alice);
        vm.expectRevert();
        chk2.releaseEscrow(escrowId);
        (, , , , , PayeeGuardCheckout.EscrowStatus status) = chk2.escrows(escrowId);
        assertTrue(status == PayeeGuardCheckout.EscrowStatus.Held);
        assertEq(evil.balanceOf(bob), 0);
        assertEq(evil.balanceOf(address(chk2)), 10e6);
        evil.disarm();
        vm.prank(alice);
        chk2.releaseEscrow(escrowId);
        assertEq(evil.balanceOf(bob), 10e6);
    }

    /// @notice C12: REENTRANCY on pay. A malicious token that calls back into
    ///         payByName mid-transferFrom must be blocked; the payment reverts
    ///         atomically (no paymentId consumed, no cap spent) and succeeds
    ///         once the token is disarmed.
    function test_adv_reentrancyOnPayBlocked() public {
        EvilReentrantToken evil = new EvilReentrantToken();
        PayeeRegistry reg2 = new PayeeRegistry();
        PayeeGuardCheckout chk2 =
            new PayeeGuardCheckout(IERC20(address(evil)), reg2, 100e6, 500e6);
        reg2.register("bob-shop", bob, _signRegisterFor(address(reg2), bobPk, "bob-shop", bob));
        evil.mint(alice, 1_000e6);
        vm.prank(alice);
        evil.approve(address(chk2), type(uint256).max);
        evil.armPay(chk2, keccak256("c12-reentry"));
        vm.prank(alice);
        vm.expectRevert();
        chk2.payByName("bob-shop", 10e6, keccak256("c12"));
        assertFalse(chk2.paymentUsed(alice, keccak256("c12")));
        assertEq(evil.balanceOf(alice), 1_000e6);
        evil.disarm();
        vm.prank(alice);
        chk2.payByName("bob-shop", 10e6, keccak256("c12"));
        assertEq(evil.balanceOf(address(chk2)), 10e6); // escrowed, first pay
    }

    /// @notice C13: a paymentId used on the STANDARD path cannot be replayed
    ///         on the GASLESS path (and vice versa — the registry of used ids
    ///         is shared across both entry points).
    function test_adv_paymentIdReuseAcrossPaths() public {
        vm.prank(alice);
        checkout.payByName("bob-shop", 10e6, keccak256("c13"));
        bytes32 paymentId = keccak256("c13");
        bytes32 nonce = checkout.authorizationNonce(alice, bob, paymentId);
        (uint8 v, bytes32 r, bytes32 s) = _signReceive(
            alicePk, alice, address(checkout), 10e6, 0, block.timestamp + 1 hours, nonce
        );
        vm.prank(attacker);
        vm.expectRevert(
            abi.encodeWithSelector(PayeeGuardCheckout.PaymentAlreadyUsed.selector, paymentId)
        );
        checkout.payByNameWithAuthorization(
            "bob-shop", alice, 10e6, paymentId, 0, block.timestamp + 1 hours, v, r, s
        );
    }

    /// @notice C14: admin functions are owner-only; zero-address guard on
    ///         allowlist and constructor.
    function test_adv_onlyOwnerAdmin() public {
        vm.prank(alice);
        vm.expectRevert();
        checkout.setAllowlisted(bob, true);
        vm.prank(alice);
        vm.expectRevert();
        checkout.setCaps(50e6, 200e6);
        vm.expectRevert(PayeeGuardCheckout.ZeroAddress.selector);
        checkout.setAllowlisted(address(0), true);
        vm.expectRevert(PayeeGuardCheckout.ZeroAddress.selector);
        new PayeeGuardCheckout(IERC20(address(0)), registry, 100e6, 500e6);
        vm.expectRevert(PayeeGuardCheckout.ZeroAddress.selector);
        new PayeeGuardCheckout(IERC20(address(token)), PayeeRegistry(address(0)), 100e6, 500e6);
    }

    /// @notice C15: auto-release after the 24h hold marks the payee as known
    ///         to the payer, so the NEXT payment settles instantly.
    function test_adv_autoReleaseMarksPayeeKnown() public {
        vm.prank(alice);
        checkout.payByName("bob-shop", 10e6, keccak256("c15"));
        bytes32 escrowId = checkout.escrowIdFor(alice, bob, keccak256("c15"));
        vm.warp(block.timestamp + 24 hours + 1);
        vm.prank(bob); // anyone may trigger the auto-release
        checkout.releaseEscrowAfterHold(escrowId);
        assertTrue(checkout.hasPaidBefore(alice, bob));
        vm.prank(alice);
        checkout.payByName("bob-shop", 5e6, keccak256("c15-second"));
        assertEq(token.balanceOf(bob), 15e6);
        assertEq(token.balanceOf(address(checkout)), 0);
    }
}

/// @notice Minimal malicious ERC-20 used by C11/C12. Its transfer functions
///         call back into the checkout mid-transfer. It is NOT a tUSD8
///         stand-in: it exists only to prove NonReentrant blocks the callback.
///         On Aevum the checkout's token is the official tUSD8, which has no
///         such hook — this test proves defence in depth, not a live threat.
contract EvilReentrantToken {
    mapping(address => uint256) public balanceOf;
    mapping(address => mapping(address => uint256)) public allowance;
    uint256 public totalSupply;
    string public name = "Evil USD8";
    string public symbol = "eUSD8";
    uint8 public decimals = 6;

    PayeeGuardCheckout public target;
    bytes32 public targetEscrow;
    bytes32 public hookPaymentId;
    uint256 public hookMode; // 0 = off, 1 = re-enter releaseEscrow, 2 = re-enter payByName

    function mint(address to, uint256 amount) external {
        balanceOf[to] += amount;
        totalSupply += amount;
    }

    function approve(address spender, uint256 amount) external returns (bool) {
        allowance[msg.sender][spender] = amount;
        return true;
    }

    function armRelease(PayeeGuardCheckout _target, bytes32 _escrowId) external {
        target = _target;
        targetEscrow = _escrowId;
        hookMode = 1;
    }

    function armPay(PayeeGuardCheckout _target, bytes32 _paymentId) external {
        target = _target;
        hookPaymentId = _paymentId;
        hookMode = 2;
    }

    function disarm() external {
        hookMode = 0;
    }

    function transfer(address to, uint256 amount) external returns (bool) {
        _hook();
        balanceOf[msg.sender] -= amount;
        balanceOf[to] += amount;
        return true;
    }

    function transferFrom(address from, address to, uint256 amount) external returns (bool) {
        _hook();
        allowance[from][msg.sender] -= amount;
        balanceOf[from] -= amount;
        balanceOf[to] += amount;
        return true;
    }

    function _hook() internal {
        if (hookMode == 1 && address(target) != address(0)) {
            target.releaseEscrow(targetEscrow);
        } else if (hookMode == 2 && address(target) != address(0)) {
            target.payByName("bob-shop", 10e6, hookPaymentId);
        }
    }
}
