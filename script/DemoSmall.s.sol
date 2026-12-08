// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Script, console} from "forge-std/Script.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {PayeeRegistry} from "../src/PayeeRegistry.sol";
import {PayeeGuardCheckout} from "../src/PayeeGuardCheckout.sol";

/// @notice Small live demo of PayeeCheck on Aevum testnet (chain 44005),
///         scaled to the 5 tUSD8 faucet budget: 2 tUSD8 escrowed + released,
///         2 tUSD8 gasless. Payer = VM deployer wallet, merchant = a fresh
///         testnet-only wallet (see ~/.aevum/demo-merchant.json).
///         Keys via env PAYER_PK / MERCHANT_PK (read from files by the
///         wrapper script, never printed).
///   forge script script/DemoSmall.s.sol --rpc-url https://rpc-test.qday.info \
///     --legacy --broadcast
interface ITUSD8 is IERC20 {
    function DOMAIN_SEPARATOR() external view returns (bytes32);
}

contract DemoSmall is Script {
    address constant REGISTRY = 0xbC8a7bEd43FA33bc41881fb569275BDDA6ed37d9;
    address constant CHECKOUT = 0x9d3483D50DaE4ff6E73Ee74E04f91aB23CB445fa;
    address constant TUSD8 = 0x456569838f1d43009A91ebA4263147Afd7233483;

    bytes32 constant EIP712_DOMAIN_TYPEHASH =
        keccak256("EIP712Domain(string name,string version,uint256 chainId,address verifyingContract)");
    bytes32 constant RECEIVE_WITH_AUTHORIZATION_TYPEHASH = keccak256(
        "ReceiveWithAuthorization(address from,address to,uint256 value,uint256 validAfter,uint256 validBefore,bytes32 nonce)"
    );

    function run() external {
        uint256 payerPk = vm.envUint("PAYER_PK");
        uint256 merchantPk = vm.envUint("MERCHANT_PK");
        address payer = vm.addr(payerPk);
        address merchant = vm.addr(merchantPk);
        PayeeRegistry registry = PayeeRegistry(REGISTRY);
        PayeeGuardCheckout checkout = PayeeGuardCheckout(CHECKOUT);
        ITUSD8 token = ITUSD8(TUSD8);
        console.log("payer   ", payer);
        console.log("merchant", merchant);
        console.log("payer tUSD8 before", token.balanceOf(payer));

        vm.startBroadcast(payerPk);

        // 1. Merchant registers "kopi-senja" (signature from the merchant key).
        registry.register("kopi-senja", merchant, _signRegister(merchantPk, registry, "kopi-senja", merchant));
        console.log("registered kopi-senja");
        (address resolved,, bool exists) = registry.resolve("kopi-senja");
        console.log("resolve exists:", exists);
        console.log("resolve addr  ", resolved);

        // 2. Admin marks it verified (deployer is the registry owner).
        registry.setVerified("kopi-senja", true);
        console.log("setVerified true");

        _payments(checkout, token, payer, merchant, payerPk);

        vm.stopBroadcast();
    }

    /// @notice 2 tUSD8 escrowed + released, then 2 tUSD8 gasless.
    function _payments(
        PayeeGuardCheckout checkout,
        ITUSD8 token,
        address payer,
        address merchant,
        uint256 payerPk
    ) internal {
        token.approve(CHECKOUT, 4e6);
        bytes32 paymentId1 = keccak256("demo-1");
        checkout.payByName("kopi-senja", 2e6, paymentId1);
        console.log("after pay1: merchant", token.balanceOf(merchant));
        console.log("after pay1: checkout", token.balanceOf(CHECKOUT));

        bytes32 escrowId = checkout.escrowIdFor(payer, merchant, paymentId1);
        checkout.releaseEscrow(escrowId);
        console.log("after release: merchant", token.balanceOf(merchant));

        bytes32 paymentId2 = keccak256("demo-2");
        (uint8 v, bytes32 r, bytes32 s, uint256 validBefore) =
            _signGasless(payerPk, checkout, token, payer, merchant, paymentId2);
        checkout.payByNameWithAuthorization("kopi-senja", payer, 2e6, paymentId2, 0, validBefore, v, r, s);
        console.log("after gasless: merchant", token.balanceOf(merchant));
        console.log("after gasless: payer   ", token.balanceOf(payer));
    }

    function _signGasless(
        uint256 payerPk,
        PayeeGuardCheckout checkout,
        ITUSD8 token,
        address payer,
        address merchant,
        bytes32 paymentId
    ) internal view returns (uint8 v, bytes32 r, bytes32 s, uint256 validBefore) {
        bytes32 nonce = checkout.authorizationNonce(payer, merchant, paymentId);
        validBefore = block.timestamp + 1 hours;
        bytes32 structHash = keccak256(
            abi.encode(
                RECEIVE_WITH_AUTHORIZATION_TYPEHASH, payer, address(checkout), 2e6, 0, validBefore, nonce
            )
        );
        bytes32 digest = keccak256(abi.encodePacked("\x19\x01", token.DOMAIN_SEPARATOR(), structHash));
        (v, r, s) = vm.sign(payerPk, digest);
    }

    function _signRegister(uint256 pk, PayeeRegistry registry, string memory name, address owner)
        internal
        view
        returns (bytes memory)
    {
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
}
