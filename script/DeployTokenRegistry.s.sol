// SPDX-License-Identifier: MIT
pragma solidity >=0.8.24;

/**
 * @title  DeployTokenRegistry
 * @notice Broadcasts a TokenRegistry deployment and persists the address to
 *         deployments/{chainId}/TokenRegistry.json.
 *
 * Required environment variables:
 *   OWNER_ADDRESS  — governance / multisig that can register and remove tokens.
 *
 * Example usage:
 *   forge script script/DeployTokenRegistry.s.sol \
 *     --rpc-url $RPC_URL \
 *     --broadcast \
 *     --private-key $DEPLOYER_KEY
 */

import {Script, console} from "forge-std/Script.sol";

import {TokenRegistry} from "src/TokenRegistry.sol";

contract DeployTokenRegistry is Script {
    function run() external {
        // ── Inputs ────────────────────────────────────────────────────────────
        address owner = vm.envAddress("OWNER_ADDRESS");

        // ── Deploy ────────────────────────────────────────────────────────────
        vm.startBroadcast();
        TokenRegistry tokenRegistry = new TokenRegistry(owner);
        vm.stopBroadcast();

        // ── Log ───────────────────────────────────────────────────────────────
        console.log("TokenRegistry deployed at:", address(tokenRegistry));
        console.log("  owner   :", owner);
        console.log("  chainId :", block.chainid);
        console.log("  block   :", block.number);

        // ── Persist ───────────────────────────────────────────────────────────
        string memory dir = string.concat("deployments/", vm.toString(block.chainid));
        vm.createDir(dir, true);

        string memory obj = "deployment";
        vm.serializeString(obj, "contractName", "TokenRegistry");
        vm.serializeAddress(obj, "address",     address(tokenRegistry));
        string memory json = vm.serializeUint(obj, "blockNumber", block.number);

        string memory path = string.concat(dir, "/TokenRegistry.json");
        vm.writeJson(json, path);
        console.log("  saved to:", path);
    }
}
