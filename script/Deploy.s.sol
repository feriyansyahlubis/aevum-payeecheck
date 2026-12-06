// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Script, console} from "forge-std/Script.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {PayeeRegistry} from "../src/PayeeRegistry.sol";
import {PayeeGuardCheckout} from "../src/PayeeGuardCheckout.sol";
import {MockUSD8} from "../src/mocks/MockUSD8.sol";

/// @notice Deploys PayeeRegistry + PayeeGuardCheckout.
///   - Aevum testnet (chain 44005): uses the real tUSD8.
///   - Local anvil (chain 31337): deploys MockUSD8 first and mints 1,000 tUSD8
///     to the deployer.
///   - Anywhere else it stops instead of deploying a mintable token.
///
///   Environment:
///     MAX_PER_TX (optional, default 100 tUSD8) and DAILY_CAP (optional,
///     default 500 tUSD8), in whole tUSD8 units.
///     DEPLOYER key via `forge script ... --account <name>` (cast wallet
///     keystore) — NEVER pass a raw private key on the command line.
///
///   forge script script/Deploy.s.sol --rpc-url https://rpc-test.qday.info \
///     --account deployer --broadcast
contract Deploy is Script {
    address constant AEVUM_TUSD8 = 0x456569838f1d43009A91ebA4263147Afd7233483;
    uint256 constant ANVIL_CHAIN = 31337;

    function run() external returns (PayeeRegistry registry, PayeeGuardCheckout checkout, address token) {
        uint256 maxPerTx = vm.envOr("MAX_PER_TX", uint256(100)) * 1e6;
        uint256 dailyCap = vm.envOr("DAILY_CAP", uint256(500)) * 1e6;

        vm.startBroadcast();
        if (AEVUM_TUSD8.code.length > 0) {
            token = AEVUM_TUSD8;
        } else {
            require(block.chainid == ANVIL_CHAIN, "tUSD8 not found on this chain. Use Aevum testnet (44005).");
            MockUSD8 mock = new MockUSD8();
            (, address deployer,) = vm.readCallers();
            mock.mint(deployer, 1_000e6);
            token = address(mock);
        }
        registry = new PayeeRegistry();
        checkout = new PayeeGuardCheckout(IERC20(token), registry, maxPerTx, dailyCap);
        vm.stopBroadcast();

        console.log("chainId   ", block.chainid);
        console.log("token     ", token);
        console.log("registry  ", address(registry));
        console.log("checkout  ", address(checkout));
        console.log("maxPerTx  ", maxPerTx);
        console.log("dailyCap  ", dailyCap);
    }
}
