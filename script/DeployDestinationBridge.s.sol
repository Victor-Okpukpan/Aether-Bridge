// SPDX-License-Identifier: MIT
pragma solidity >=0.8.24;

/**
 * @title  DeployDestinationBridge
 * @notice Broadcasts a DestinationBridge deployment and persists the address to
 *         deployments/{chainId}/DestinationBridge.json.
 *
 * Required environment variables:
 *   TOKEN_REGISTRY_ADDRESS  — deployed TokenRegistry on the destination chain (Base Sepolia).
 *   LIQUIDITY_POOL_ADDRESS  — deployed LiquidityPool on the destination chain (Base Sepolia).
 *   RELAYER_ADDRESS         — off-chain relayer EOA authorised to call `relay`.
 *   OWNER_ADDRESS           — governance / multisig that can rotate the relayer.
 *
 * Example usage:
 *   forge script script/DeployDestinationBridge.s.sol \
 *     --rpc-url $BASE_SEPOLIA_RPC_URL \
 *     --broadcast \
 *     --private-key $DEPLOYER_KEY
 */

import {Script, console} from "forge-std/Script.sol";

import {DestinationBridge} from "src/DestinationBridge.sol";

contract DeployDestinationBridge is Script {
    function run() external {
        // ── Inputs ────────────────────────────────────────────────────────────
        address tokenRegistry = vm.envAddress("TOKEN_REGISTRY_ADDRESS");
        address liquidityPool = vm.envAddress("LIQUIDITY_POOL_ADDRESS");
        address relayer       = vm.envAddress("RELAYER_ADDRESS");
        address owner         = vm.envAddress("OWNER_ADDRESS");

        // ── Deploy ────────────────────────────────────────────────────────────
        vm.startBroadcast();
        DestinationBridge destinationBridge =
            new DestinationBridge(tokenRegistry, liquidityPool, relayer, owner);
        vm.stopBroadcast();

        // ── Log ───────────────────────────────────────────────────────────────
        console.log("DestinationBridge deployed at:", address(destinationBridge));
        console.log("  tokenRegistry :", tokenRegistry);
        console.log("  liquidityPool :", liquidityPool);
        console.log("  relayer       :", relayer);
        console.log("  owner         :", owner);
        console.log("  chainId       :", block.chainid);
        console.log("  block         :", block.number);

        // ── Persist ───────────────────────────────────────────────────────────
        string memory dir = string.concat("deployments/", vm.toString(block.chainid));
        vm.createDir(dir, true);

        string memory obj = "deployment";
        vm.serializeString(obj, "contractName", "DestinationBridge");
        vm.serializeAddress(obj, "address",     address(destinationBridge));
        string memory json = vm.serializeUint(obj, "blockNumber", block.number);

        string memory path = string.concat(dir, "/DestinationBridge.json");
        vm.writeJson(json, path);
        console.log("  saved to      :", path);
    }
}
