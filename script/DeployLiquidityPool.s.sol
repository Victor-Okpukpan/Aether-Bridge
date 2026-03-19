// SPDX-License-Identifier: MIT
pragma solidity >=0.8.24;

/**
 * @title  DeployLiquidityPool
 * @notice Broadcasts a LiquidityPool deployment and persists the address to
 *         deployments/{chainId}/LiquidityPool.json.
 *
 * Required environment variables:
 *   FEE_MANAGER_ADDRESS  — deployed FeeManager that calculates LP and protocol fees.
 *   BRIDGE_ADDRESS       — address authorised to call `release` on the pool.
 *   OWNER_ADDRESS        — governance / multisig that can register tokens and set bridge.
 *
 * NOTE: BRIDGE_ADDRESS can be set to any non-zero placeholder (e.g. the deployer's EOA)
 *       during initial deployment if DestinationBridge has not yet been deployed.
 *       Call `LiquidityPool.setBridge(destinationBridge)` from the owner account once
 *       DestinationBridge is live to complete the wiring.
 *
 * Example usage:
 *   forge script script/DeployLiquidityPool.s.sol \
 *     --rpc-url $RPC_URL \
 *     --broadcast \
 *     --private-key $DEPLOYER_KEY
 */

import {Script, console} from "forge-std/Script.sol";

import {LiquidityPool} from "src/LiquidityPool.sol";

contract DeployLiquidityPool is Script {
    function run() external {
        // ── Inputs ────────────────────────────────────────────────────────────
        address feeManager = vm.envAddress("FEE_MANAGER_ADDRESS");
        address bridge     = vm.envAddress("BRIDGE_ADDRESS");
        address owner      = vm.envAddress("OWNER_ADDRESS");

        // ── Deploy ────────────────────────────────────────────────────────────
        vm.startBroadcast();
        LiquidityPool liquidityPool = new LiquidityPool(feeManager, bridge, owner);
        vm.stopBroadcast();

        // ── Log ───────────────────────────────────────────────────────────────
        console.log("LiquidityPool deployed at:", address(liquidityPool));
        console.log("  feeManager :", feeManager);
        console.log("  bridge     :", bridge);
        console.log("  owner      :", owner);
        console.log("  chainId    :", block.chainid);
        console.log("  block      :", block.number);

        // ── Persist ───────────────────────────────────────────────────────────
        string memory dir = string.concat("deployments/", vm.toString(block.chainid));
        vm.createDir(dir, true);

        string memory obj = "deployment";
        vm.serializeString(obj, "contractName", "LiquidityPool");
        vm.serializeAddress(obj, "address",     address(liquidityPool));
        string memory json = vm.serializeUint(obj, "blockNumber", block.number);

        string memory path = string.concat(dir, "/LiquidityPool.json");
        vm.writeJson(json, path);
        console.log("  saved to   :", path);
    }
}
