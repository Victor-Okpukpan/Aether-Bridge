// SPDX-License-Identifier: MIT
pragma solidity >=0.8.24;

/**
 * @title  DeployFeeManager
 * @notice Broadcasts a FeeManager deployment and persists the address to
 *         deployments/{chainId}/FeeManager.json.
 *
 * Required environment variables:
 *   TREASURY_ADDRESS  — address that receives the protocol fee slice.
 *   OWNER_ADDRESS     — governance / multisig that can update fee parameters.
 *
 * Example usage:
 *   forge script script/DeployFeeManager.s.sol \
 *     --rpc-url $RPC_URL \
 *     --broadcast \
 *     --private-key $DEPLOYER_KEY
 */

import {Script, console} from "forge-std/Script.sol";

import {FeeManager} from "src/FeeManager.sol";

contract DeployFeeManager is Script {
    function run() external {
        // ── Inputs ────────────────────────────────────────────────────────────
        address treasury = vm.envAddress("TREASURY_ADDRESS");
        address owner    = vm.envAddress("OWNER_ADDRESS");

        // ── Deploy ────────────────────────────────────────────────────────────
        vm.startBroadcast();
        FeeManager feeManager = new FeeManager(treasury, owner);
        vm.stopBroadcast();

        // ── Log ───────────────────────────────────────────────────────────────
        console.log("FeeManager deployed at:", address(feeManager));
        console.log("  treasury :", treasury);
        console.log("  owner    :", owner);
        console.log("  chainId  :", block.chainid);
        console.log("  block    :", block.number);

        // ── Persist ───────────────────────────────────────────────────────────
        // Ensure deployments/{chainId}/ exists before writing.
        string memory dir = string.concat("deployments/", vm.toString(block.chainid));
        vm.createDir(dir, true);

        // Serialize each field into the "deployment" JSON object, then write.
        string memory obj = "deployment";
        vm.serializeString(obj, "contractName", "FeeManager");
        vm.serializeAddress(obj, "address",     address(feeManager));
        string memory json = vm.serializeUint(obj, "blockNumber", block.number);

        string memory path = string.concat(dir, "/FeeManager.json");
        vm.writeJson(json, path);
        console.log("  saved to :", path);
    }
}
