// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";
import {PayeeRegistry} from "../../src/PayeeRegistry.sol";
import {PayeeGuardCheckout} from "../../src/PayeeGuardCheckout.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IERC20Metadata} from "@openzeppelin/contracts/token/ERC20/extensions/IERC20Metadata.sol";

/// @notice Minimal view of the real tUSD8: ERC-20 metadata + EIP-712 domain.
interface ITUSD8 is IERC20Metadata {
    function DOMAIN_SEPARATOR() external view returns (bytes32);
}

/// @notice Fork test against the REAL tUSD8 on Aevum testnet (chain 44005).
///         Read-only w.r.t. the live chain: runs on a local fork, no wallet,
///         no faucet, no broadcast. Proves the contracts work with the real
///         token — including its EIP-3009 domain ("tUSD8", version "2").
///
///         forge test --match-contract AevumForkTest \
///           --fork-url https://rpc-test.qday.info
contract AevumForkTest is Test {
    address constant TUSD8 = 0x456569838f1d43009A91ebA4263147Afd7233483;

    PayeeRegistry registry;
    PayeeGuardCheckout checkout;
    ITUSD8 token;

    uint256 payerPk = 0xF09C;
    address payer;
    uint256 merchantPk = 0xF0A7;
    address merchant;

    bytes32 constant EIP712_DOMAIN_TYPEHASH =
        keccak256("EIP712Domain(string name,string version,uint256 chainId,address verifyingContract)");

    function setUp() public {
        // Plain `forge test` (no fork) skips this suite; the fork run executes it.
        if (block.chainid != 44005) vm.skip(true);
        token = ITUSD8(TUSD8);
        registry = new PayeeRegistry();
        checkout = new PayeeGuardCheckout(IERC20(address(token)), registry, 100e6, 500e6);
        payer = vm.addr(payerPk);
        merchant = vm.addr(merchantPk);
        deal(TUSD8, payer, 1_000e6);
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

    function test_fork_realTokenBasics() public view {
        assertEq(token.decimals(), 6);
        assertEq(token.symbol(), "tUSD8");
        assertEq(token.balanceOf(payer), 1_000e6);
    }

    function test_fork_registerPayReleaseWithRealTUSD8() public {
        registry.register("kopi-senja", merchant, _signRegister(merchantPk, "kopi-senja", merchant));
        (address resolved,, bool exists) = registry.resolve("kopi-senja");
        assertTrue(exists);
        assertEq(resolved, merchant);

        vm.prank(payer);
        checkout.payByName("kopi-senja", 12e6, keccak256("fork-order-1"));
        assertEq(token.balanceOf(merchant), 0);
        assertEq(token.balanceOf(address(checkout)), 12e6);

        bytes32 escrowId = checkout.escrowIdFor(payer, merchant, keccak256("fork-order-1"));
        vm.prank(payer);
        checkout.releaseEscrow(escrowId);
        assertEq(token.balanceOf(merchant), 12e6);
    }

    function test_fork_gaslessWithRealTUSD8() public {
        registry.register("kopi-senja", merchant, _signRegister(merchantPk, "kopi-senja", merchant));
        checkout.setAllowlisted(merchant, true);
        bytes32 paymentId = keccak256("fork-gasless-1");
        bytes32 nonce = checkout.authorizationNonce(payer, merchant, paymentId);
        bytes32 domainSeparator = token.DOMAIN_SEPARATOR();
        bytes32 structHash = keccak256(
            abi.encode(
                keccak256(
                    "ReceiveWithAuthorization(address from,address to,uint256 value,uint256 validAfter,uint256 validBefore,bytes32 nonce)"
                ),
                payer,
                address(checkout),
                5e6,
                0,
                block.timestamp + 1 hours,
                nonce
            )
        );
        bytes32 digest =
            keccak256(abi.encodePacked("\x19\x01", domainSeparator, structHash));
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(payerPk, digest);
        vm.prank(merchant); // relayer: anyone
        checkout.payByNameWithAuthorization(
            "kopi-senja", payer, 5e6, paymentId, 0, block.timestamp + 1 hours, v, r, s
        );
        assertEq(token.balanceOf(merchant), 5e6);
    }
}
