// SPDX-License-Identifier: MIT
pragma solidity >=0.8.24;

/**
 * @title  DeploySourceBridge
 * @notice Broadcasts a SourceBridge deployment and persists the address to
 *         deployments/{chainId}/SourceBridge.json.
 *
 * Required environment variables:
 *   TOKEN_REGISTRY_ADDRESS  — deployed TokenRegistry on the source chain (Sepolia).
 *   FEE_MANAGER_ADDRESS     — deployed FeeManager on the source chain (Sepolia).
 *   OWNER_ADDRESS           — governance / multisig that can pause and recover funds.
 *
 * Example usage:
 *   forge script script/DeploySourceBridge.s.sol \
 *     --rpc-url $SEPOLIA_RPC_URL \
 *     --broadcast \
 *     --private-key $DEPLOYER_KEY
 */

import {Script, console} from "forge-std/Script.sol";

import {SourceBridge} from "src/SourceBridge.sol";

contract DeploySourceBridge is Script {
    function run() external {
        // ── Inputs ────────────────────────────────────────────────────────────
        address tokenRegistry = vm.envAddress("TOKEN_REGISTRY_ADDRESS");
        address feeManager    = vm.envAddress("FEE_MANAGER_ADDRESS");
        address owner         = vm.envAddress("OWNER_ADDRESS");

        // ── Deploy ────────────────────────────────────────────────────────────
        vm.startBroadcast();
        SourceBridge sourceBridge = new SourceBridge(tokenRegistry, feeManager, owner);
        vm.stopBroadcast();

        // ── Log ───────────────────────────────────────────────────────────────
        console.log("SourceBridge deployed at:", address(sourceBridge));
        console.log("  tokenRegistry :", tokenRegistry);
        console.log("  feeManager    :", feeManager);
        console.log("  owner         :", owner);
        console.log("  chainId       :", block.chainid);
        console.log("  block         :", block.number);

        // ── Persist ───────────────────────────────────────────────────────────
        string memory dir = string.concat("deployments/", vm.toString(block.chainid));
        vm.createDir(dir, true);

        string memory obj = "deployment";
        vm.serializeString(obj, "contractName", "SourceBridge");
        vm.serializeAddress(obj, "address",     address(sourceBridge));
        string memory json = vm.serializeUint(obj, "blockNumber", block.number);

        string memory path = string.concat(dir, "/SourceBridge.json");
        vm.writeJson(json, path);
        console.log("  saved to      :", path);
    }
}
