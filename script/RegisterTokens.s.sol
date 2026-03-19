// SPDX-License-Identifier: MIT
pragma solidity >=0.8.24;

/**
 * @title  RegisterTokens
 * @notice Reads token configuration from config/tokens.{chainId}.json and registers
 *         each token in both TokenRegistry and LiquidityPool in a single broadcast.
 *
 *         Contract addresses are loaded automatically from the manifest written by
 *         DeployAll.s.sol at deployments/{chainId}/deployed.json — no extra env vars
 *         are required for addresses.
 *
 * ── Config file format ────────────────────────────────────────────────────────
 *
 *   Create config/tokens.{chainId}.json before running this script.
 *   Each element of the array is one token pair:
 *
 *   [
 *     {
 *       "destToken":  "0x0000000000000000000000000000000000000000",
 *       "lpDecimals": 18,
 *       "lpName":     "Aether ETH LP",
 *       "lpSymbol":   "aETH-LP",
 *       "sourceToken":"0x0000000000000000000000000000000000000000"
 *     },
 *     {
 *       "destToken":  "<BASE_SEPOLIA_USDC>",
 *       "lpDecimals": 6,
 *       "lpName":     "Aether USDC LP",
 *       "lpSymbol":   "aUSDC-LP",
 *       "sourceToken":"<SEPOLIA_USDC>"
 *     }
 *   ]
 *
 *   IMPORTANT: JSON object keys MUST be in alphabetical order for Foundry's
 *   vm.parseJson / abi.decode to map correctly to the TokenConfig struct.
 *   The order above (destToken, lpDecimals, lpName, lpSymbol, sourceToken)
 *   is already alphabetical.
 *
 *   NOTE: Native ETH must be included as an explicit entry with both
 *   sourceToken and destToken set to address(0).  address(0) is the canonical
 *   sentinel for native ETH throughout the Aether Bridge protocol.
 *
 * ── Skip behaviour ────────────────────────────────────────────────────────────
 *
 *   If a token's sourceToken is already registered in TokenRegistry, the
 *   registry call is skipped.  If the pool already has an LP token for the
 *   destToken, the pool call is skipped.  Both checks are independent so a
 *   partially-registered token (registry only, pool only) is handled cleanly.
 *
 * ── Example usage ─────────────────────────────────────────────────────────────
 *
 *   forge script script/RegisterTokens.s.sol \
 *     --rpc-url $RPC_URL \
 *     --broadcast \
 *     --private-key $OWNER_KEY
 */

import {Script, console} from "forge-std/Script.sol";

import {TokenRegistry} from "src/TokenRegistry.sol";
import {LiquidityPool} from "src/LiquidityPool.sol";

contract RegisterTokens is Script {

    /*//////////////////////////////////////////////////////////////
                         TYPE DECLARATIONS
    //////////////////////////////////////////////////////////////*/

    /// @dev Mirrors the config JSON schema.
    ///      Fields MUST be in alphabetical order — Foundry's vm.parseJson sorts
    ///      JSON keys before ABI-encoding them for abi.decode.
    struct TokenConfig {
        address destToken;
        uint8   lpDecimals;
        string  lpName;
        string  lpSymbol;
        address sourceToken;
    }

    /*//////////////////////////////////////////////////////////////
                               ENTRY POINT
    //////////////////////////////////////////////////////////////*/

    function run() external {
        // ── Load deployed addresses from manifest ──────────────────────────────
        string memory manifestPath = string.concat(
            "deployments/", vm.toString(block.chainid), "/deployed.json"
        );
        string memory manifest = vm.readFile(manifestPath);

        TokenRegistry tokenRegistry = TokenRegistry(
            vm.parseJsonAddress(manifest, ".TokenRegistry")
        );
        LiquidityPool liquidityPool = LiquidityPool(payable(
            vm.parseJsonAddress(manifest, ".LiquidityPool")
        ));

        // ── Load token config ──────────────────────────────────────────────────
        string memory configPath = string.concat(
            "config/tokens.", vm.toString(block.chainid), ".json"
        );
        string memory configJson = vm.readFile(configPath);

        TokenConfig[] memory configs = abi.decode(
            vm.parseJson(configJson),
            (TokenConfig[])
        );

        console.log("RegisterTokens: loaded %s token(s) from %s", configs.length, configPath);
        console.log("  TokenRegistry :", address(tokenRegistry));
        console.log("  LiquidityPool :", address(liquidityPool));
        console.log("");

        // ── Pre-flight: determine which tokens need registration ────────────────
        //    View calls happen outside the broadcast — no gas is spent and no
        //    transaction is sent for already-registered tokens.
        bool[] memory registerInRegistry = new bool[](configs.length);
        bool[] memory registerInPool     = new bool[](configs.length);
        uint256 pendingCount;

        for (uint256 i; i < configs.length; ) {
            TokenConfig memory cfg = configs[i];

            registerInRegistry[i] = !tokenRegistry.isSupported(cfg.sourceToken);
            registerInPool[i]     = liquidityPool.lpToken(cfg.destToken) == address(0);

            if (registerInRegistry[i] || registerInPool[i]) {
                ++pendingCount;
            } else {
                console.log(
                    "  [skip] sourceToken %s already registered - skipping",
                    vm.toString(cfg.sourceToken)
                );
            }

            unchecked { ++i; }
        }

        if (pendingCount == 0) {
            console.log("All tokens already registered. Nothing to do.");
            return;
        }

        // ── Broadcast registrations ────────────────────────────────────────────
        vm.startBroadcast();

        for (uint256 i; i < configs.length; ) {
            TokenConfig memory cfg = configs[i];

            if (registerInRegistry[i]) {
                tokenRegistry.registerToken(cfg.sourceToken, cfg.destToken);
            }

            if (registerInPool[i]) {
                liquidityPool.registerToken(
                    cfg.destToken,
                    cfg.lpName,
                    cfg.lpSymbol,
                    cfg.lpDecimals
                );
            }

            if (registerInRegistry[i] || registerInPool[i]) {
                string memory label = cfg.sourceToken == address(0)
                    ? "Native ETH"
                    : vm.toString(cfg.sourceToken);

                console.log(
                    "  [ok] %s  registry=%s  pool=%s",
                    label,
                    registerInRegistry[i] ? "registered" : "skipped",
                    registerInPool[i]     ? "registered" : "skipped"
                );
            }

            unchecked { ++i; }
        }

        vm.stopBroadcast();

        console.log("");
        console.log("Done. %s token(s) processed.", pendingCount);
    }
}
