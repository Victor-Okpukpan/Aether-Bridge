// SPDX-License-Identifier: MIT
pragma solidity >=0.8.24;

/**
 * @title  DeployAll
 * @notice Deploys the complete Aether Bridge protocol on a single chain in the
 *         correct dependency order, wires contracts together, and writes a
 *         manifest to deployments/{chainId}/deployed.json.
 *
 * ┌─────────────────────────────────────────────────────────────────────────┐
 * │  IMPORTANT — run once per chain                                         │
 * │                                                                         │
 * │  The Aether Bridge is bidirectional between Sepolia and Base Sepolia.   │
 * │  This script must be executed separately on BOTH chains, each time      │
 * │  pointed at the correct RPC URL and environment variable file:          │
 * │                                                                         │
 * │    # Sepolia (source chain)                                             │
 * │    forge script script/DeployAll.s.sol --rpc-url $SEPOLIA_RPC_URL ...  │
 * │                                                                         │
 * │    # Base Sepolia (destination chain)                                   │
 * │    forge script script/DeployAll.s.sol --rpc-url $BASE_SEPOLIA_RPC_URL │
 * │                                                                         │
 * │  Use separate .env files (e.g. .env.sepolia / .env.base-sepolia) to    │
 * │  supply the correct addresses for each chain.                           │
 * └─────────────────────────────────────────────────────────────────────────┘
 *
 * Deployment order and wiring:
 *   1. FeeManager          (treasury, owner)
 *   2. TokenRegistry       (owner)
 *   3. LiquidityPool       (feeManager, placeholder bridge = deployer EOA, owner)
 *   4. SourceBridge        (tokenRegistry, feeManager, owner)
 *   5. DestinationBridge   (tokenRegistry, liquidityPool, relayer, owner)
 *   6. LiquidityPool.setBridge(destinationBridge)   ← completes the wiring
 *
 * Required environment variables:
 *   TREASURY_ADDRESS  — address that receives the protocol fee slice.
 *   RELAYER_ADDRESS   — off-chain relayer EOA authorised to call `relay`.
 *   OWNER_ADDRESS     — governance / multisig for all contracts.
 */

import {Script, console} from "forge-std/Script.sol";

import {FeeManager}        from "src/FeeManager.sol";
import {TokenRegistry}     from "src/TokenRegistry.sol";
import {LiquidityPool}     from "src/LiquidityPool.sol";
import {SourceBridge}      from "src/SourceBridge.sol";
import {DestinationBridge} from "src/DestinationBridge.sol";

contract DeployAll is Script {
    function run() external {
        // ── Inputs ────────────────────────────────────────────────────────────
        address treasury = vm.envAddress("TREASURY_ADDRESS");
        address relayer  = vm.envAddress("RELAYER_ADDRESS");
        address owner    = vm.envAddress("OWNER_ADDRESS");

        // ── Deploy ────────────────────────────────────────────────────────────
        vm.startBroadcast();

        // 1. FeeManager
        FeeManager feeManager = new FeeManager(treasury, owner);

        // 2. TokenRegistry
        TokenRegistry tokenRegistry = new TokenRegistry(owner);

        // 3. LiquidityPool
        //    LiquidityPool requires a non-zero bridge address at construction.
        //    We use the deployer's EOA as a placeholder; it is replaced in step 6
        //    once DestinationBridge is known.
        address deployer = msg.sender;
        LiquidityPool liquidityPool = new LiquidityPool(
            address(feeManager),
            deployer, // temporary bridge placeholder — overwritten below
            owner
        );

        // 4. SourceBridge
        SourceBridge sourceBridge = new SourceBridge(
            address(tokenRegistry),
            address(feeManager),
            owner
        );

        // 5. DestinationBridge
        DestinationBridge destinationBridge = new DestinationBridge(
            address(tokenRegistry),
            address(liquidityPool),
            relayer,
            owner
        );

        // 6. Wire: replace the placeholder bridge with the real DestinationBridge.
        //    setBridge is onlyOwner; during broadcast msg.sender == the deployer
        //    key, which was passed as owner_ above, so this call succeeds.
        liquidityPool.setBridge(address(destinationBridge));

        vm.stopBroadcast();

        // ── Log summary table ─────────────────────────────────────────────────
        console.log("");
        console.log("============================================================");
        console.log("  Aether Bridge - deployment summary");
        console.log("  chainId :", block.chainid);
        console.log("  block   :", block.number);
        console.log("------------------------------------------------------------");
        console.log("  FeeManager        :", address(feeManager));
        console.log("  TokenRegistry     :", address(tokenRegistry));
        console.log("  LiquidityPool     :", address(liquidityPool));
        console.log("  SourceBridge      :", address(sourceBridge));
        console.log("  DestinationBridge :", address(destinationBridge));
        console.log("------------------------------------------------------------");
        console.log("  treasury          :", treasury);
        console.log("  relayer           :", relayer);
        console.log("  owner             :", owner);
        console.log("============================================================");
        console.log("");

        // ── Persist manifest ──────────────────────────────────────────────────
        string memory dir = string.concat("deployments/", vm.toString(block.chainid));
        vm.createDir(dir, true);

        // Build a single JSON object with every contract address.
        string memory obj = "manifest";
        vm.serializeAddress(obj, "FeeManager",        address(feeManager));
        vm.serializeAddress(obj, "TokenRegistry",     address(tokenRegistry));
        vm.serializeAddress(obj, "LiquidityPool",     address(liquidityPool));
        vm.serializeAddress(obj, "SourceBridge",      address(sourceBridge));
        string memory json = vm.serializeAddress(obj, "DestinationBridge", address(destinationBridge));

        string memory path = string.concat(dir, "/deployed.json");
        vm.writeJson(json, path);
        console.log("  manifest saved to:", path);
        console.log("");
    }
}
