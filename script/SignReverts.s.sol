// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Script, console} from "forge-std/Script.sol";
import {PayeeRegistry} from "../src/PayeeRegistry.sol";

/// @notice Prints the EIP-712 register signatures for the two typo-guard
///         revert demos (squat "kopi_senja", typo "kopi-senjx"). Run AFTER
///         DemoSmall (so the merchant nonce is current), then submit each
///         with `cast send` — the tx reverts on-chain, which IS the evidence.
///   forge script script/SignReverts.s.sol --rpc-url https://rpc-test.qday.info
contract SignReverts is Script {
    address constant REGISTRY = 0xbC8a7bEd43FA33bc41881fb569275BDDA6ed37d9;

    bytes32 constant EIP712_DOMAIN_TYPEHASH =
        keccak256("EIP712Domain(string name,string version,uint256 chainId,address verifyingContract)");

    function run() external view {
        uint256 merchantPk = vm.envUint("MERCHANT_PK");
        address merchant = vm.addr(merchantPk);
        PayeeRegistry registry = PayeeRegistry(REGISTRY);
        console.log("merchant", merchant);
        console.log("nonce   ", registry.nonces(merchant));
        console.log("sig_kopi_senja:");
        console.logBytes(_signRegister(merchantPk, registry, "kopi_senja", merchant));
        console.log("sig_kopi-senjx:");
        console.logBytes(_signRegister(merchantPk, registry, "kopi-senjx", merchant));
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
