# Aether Bridge

A non-custodial cross-chain bridge between **Sepolia** and **Base Sepolia** written in Solidity with Foundry. Liquidity providers earn fees on every relay; governance is handled by an `Ownable2Step` multisig pattern throughout.

> **Unaudited.** Do not deploy to mainnet without a professional security review.

---

## How it works

```
User (Sepolia)                  Off-chain relayer              LP (Base Sepolia)
      |                                |                               |
      |-- depositETH / depositToken -->|                               |
      |   (SourceBridge emits          |                               |
      |    DepositInitiated event)     |                               |
      |                                |-- relay() ------------------>|
      |                                |   (DestinationBridge marks   |
      |                                |    nonce, calls pool.release)|
      |                                |                               |-- net amount --> recipient
      |                                |                               |-- LP fee stays in reserve
      |                                |                               |-- protocol fee --> treasury
```

1. A user calls `depositETH` or `depositToken` on **SourceBridge**. The contract validates the token against `TokenRegistry`, computes an informational fee via `FeeManager`, emits `DepositInitiated`, and increments a nonce.
2. An off-chain relayer observes the event and calls `relay` on **DestinationBridge**. The nonce is marked processed *before* any external call (CEI pattern), preventing double-relay.
3. `DestinationBridge` looks up the destination token in `TokenRegistry` and calls `LiquidityPool.release`, which sends the net amount to the recipient, keeps the LP fee in the reserve (raising the LP token exchange rate), and forwards the protocol fee to the treasury.

The protocol is **bidirectional**: each chain runs a full deployment (SourceBridge + DestinationBridge + LiquidityPool + TokenRegistry), so funds can flow in either direction.

---

## Contracts

| Contract | Purpose |
|---|---|
| `AetherLPToken` | ERC-20 LP token deployed per pool. Decimals match the underlying asset. Only the pool contract may mint or burn. |
| `FeeManager` | Calculates relay fees in basis points (default 5 bps). Splits the fee 80% to LPs and 20% to treasury. Owner-adjustable within hard caps. |
| `TokenRegistry` | Maps source-chain token addresses to destination-chain equivalents. `address(0)` is the sentinel for native ETH. |
| `LiquidityPool` | Holds ETH and ERC-20 reserves. Share-based accounting: LP token price rises monotonically as fees accumulate. Deploys one `AetherLPToken` per registered asset. |
| `SourceBridge` | Accepts deposits on the source chain. Pausable; includes an owner-only recovery function for stuck funds. |
| `DestinationBridge` | Settles cross-chain transfers. Only the designated relayer may call `relay`. Owner can rotate the relayer. |

All contracts use `Ownable2Step` (two-step ownership transfer), `ReentrancyGuard` / `ReentrancyGuardTransient`, and OpenZeppelin 5.3.0.

---

## Repo structure

```
aether-bridge/
├── src/
│   ├── AetherLPToken.sol
│   ├── FeeManager.sol
│   ├── TokenRegistry.sol
│   ├── LiquidityPool.sol
│   ├── SourceBridge.sol
│   └── DestinationBridge.sol
├── test/
│   ├── *.t.sol          # unit + fuzz tests
│   └── *.tree           # branching-tree specs for each contract
├── script/
│   ├── DeployFeeManager.s.sol
│   ├── DeployTokenRegistry.s.sol
│   ├── DeployLiquidityPool.s.sol
│   ├── DeploySourceBridge.s.sol
│   ├── DeployDestinationBridge.s.sol
│   ├── DeployAll.s.sol       # deploys and wires the full protocol in one shot
│   └── RegisterTokens.s.sol  # registers token pairs post-deployment
├── config/
│   └── tokens.example.json   # template for per-chain token config
├── deployments/              # created at runtime; gitignored by default
│   └── {chainId}/
│       ├── FeeManager.json
│       ├── TokenRegistry.json
│       ├── LiquidityPool.json
│       ├── SourceBridge.json
│       ├── DestinationBridge.json
│       └── deployed.json     # full manifest written by DeployAll
└── foundry.toml
```

---

## Prerequisites

- [Foundry](https://getfoundry.sh) — `curl -L https://foundry.paradigm.xyz | bash && foundryup`
- Git

---

## Install dependencies

```bash
git clone <repo-url> aether-bridge
cd aether-bridge
forge install
```

`forge install` pulls `lib/forge-std` and OpenZeppelin contracts declared in `foundry.lock`.

---

## Compile

```bash
forge build
```

Expected output: `Compiler run successful!`

---

## Test

```bash
forge test                                       # run all tests
forge test -vvv                                  # with call traces
forge test --match-contract LiquidityPool        # single suite
```

The test suite uses the branching-tree technique: each `.tree` file in `test/` defines the state tree, and each `.t.sol` implements it with modifier-based preconditions. Fuzz tests run 256 iterations by default.

---

## Deployment

The bridge must be deployed on **both chains** (Sepolia and Base Sepolia).

### 1. Encrypt your deployer key with cast wallet

Private keys are never stored in `.env` files or passed on the command line. All deployments use a `cast` keystore account encrypted with a password on disk.

**Import your deployer key once:**

```bash
cast wallet import deployer --interactive
# Enter your private key when prompted, then set a password.
# The encrypted keystore is saved to ~/.foundry/keystores/deployer
```

You can verify it was stored correctly:

```bash
cast wallet list
# deployer (Local)
```

All `forge script` commands in this README use `--account deployer`. Foundry will prompt for your keystore password at broadcast time — nothing sensitive ever touches a file or an environment variable.

---

### 2. Set environment variables

No private keys belong in `.env`. These files only contain public addresses and RPC URLs.

Create the `.env` file and `source` it before running each script.

**`.env`**
```bash
RPC_URL=https://rpc.sepolia.org    # or your Alchemy / Infura endpoint
OWNER_ADDRESS=0x...                # governance multisig
TREASURY_ADDRESS=0x...             # receives the protocol fee slice
RELAYER_ADDRESS=0x...              # off-chain relayer EOA

RPC_URL=https://sepolia.base.org
OWNER_ADDRESS=0x...
TREASURY_ADDRESS=0x...
RELAYER_ADDRESS=0x...
```

> During testnet deployment `OWNER_ADDRESS` may be the same address as your deployer EOA, but they should be separated in production.

---

### 3. Option A — Full deployment in one shot (recommended)

Deploys all five contracts, wires them together, and writes `deployments/{chainId}/deployed.json`. Run once per chain.

```bash
# Sepolia
source .env
forge script script/DeployAll.s.sol \
  --rpc-url $RPC_URL \
  --broadcast \
  --account deployer
```

The script deploys in dependency order:

1. `FeeManager` (`TREASURY_ADDRESS`, `OWNER_ADDRESS`)
2. `TokenRegistry` (`OWNER_ADDRESS`)
3. `LiquidityPool` (`FeeManager` address, deployer EOA as placeholder bridge, `OWNER_ADDRESS`)
4. `SourceBridge` (`TokenRegistry`, `FeeManager`, `OWNER_ADDRESS`)
5. `DestinationBridge` (`TokenRegistry`, `LiquidityPool`, `RELAYER_ADDRESS`, `OWNER_ADDRESS`)
6. Calls `LiquidityPool.setBridge(DestinationBridge)` to replace the placeholder

---

### 3. Option B — Individual scripts

Use these when deploying contracts separately, e.g. to upgrade a single component.

```bash
source .env

# 1. FeeManager  (reads: TREASURY_ADDRESS, OWNER_ADDRESS)
forge script script/DeployFeeManager.s.sol \
  --rpc-url $RPC_URL --broadcast --account deployer

# 2. TokenRegistry  (reads: OWNER_ADDRESS)
forge script script/DeployTokenRegistry.s.sol \
  --rpc-url $RPC_URL --broadcast --account deployer

# 3. LiquidityPool  (reads: FEE_MANAGER_ADDRESS, BRIDGE_ADDRESS, OWNER_ADDRESS)
#    Set BRIDGE_ADDRESS to any non-zero placeholder (e.g. your deployer EOA).
#    Update it later once DestinationBridge is deployed:
#    cast send $POOL "setBridge(address)" $DEST_BRIDGE --account deployer --rpc-url $RPC_URL
export FEE_MANAGER_ADDRESS=0x...
export BRIDGE_ADDRESS=$OWNER_ADDRESS
forge script script/DeployLiquidityPool.s.sol \
  --rpc-url $RPC_URL --broadcast --account deployer

# 4. SourceBridge  (reads: TOKEN_REGISTRY_ADDRESS, FEE_MANAGER_ADDRESS, OWNER_ADDRESS)
export TOKEN_REGISTRY_ADDRESS=0x...
forge script script/DeploySourceBridge.s.sol \
  --rpc-url $RPC_URL --broadcast --account deployer

# 5. DestinationBridge  (reads: TOKEN_REGISTRY_ADDRESS, LIQUIDITY_POOL_ADDRESS, RELAYER_ADDRESS, OWNER_ADDRESS)
export LIQUIDITY_POOL_ADDRESS=0x...
forge script script/DeployDestinationBridge.s.sol \
  --rpc-url $RPC_URL --broadcast --account deployer
```

Each script writes a JSON file to `deployments/{chainId}/` with the contract name, address, and deployment block number.

---

### 4. Register supported tokens

After deploying on both chains, register token pairs. The script reads contract addresses from `deployments/{chainId}/deployed.json` automatically.

**Create a config file for each chain:**

```bash
cp config/tokens.example.json config/tokens.11155111.json   # Sepolia
cp config/tokens.example.json config/tokens.84532.json      # Base Sepolia
```

Edit each file. Keys must be in alphabetical order (Foundry JSON parsing requirement). Use `address(0)` (`0x0000...0000`) for native ETH on both sides:

```json
[
  {
    "destToken":  "0x0000000000000000000000000000000000000000",
    "lpDecimals": 18,
    "lpName":     "Aether ETH LP",
    "lpSymbol":   "aETH-LP",
    "sourceToken":"0x0000000000000000000000000000000000000000"
  },
  {
    "destToken":  "<DEST_CHAIN_USDC_ADDRESS>",
    "lpDecimals": 6,
    "lpName":     "Aether USDC LP",
    "lpSymbol":   "aUSDC-LP",
    "sourceToken":"<SOURCE_CHAIN_USDC_ADDRESS>"
  }
]
```

**Run on each chain:**

```bash
source .env
forge script script/RegisterTokens.s.sol \
  --rpc-url $RPC_URL --broadcast --account deployer
```

Tokens already registered in either contract are skipped automatically — safe to re-run.

---

## Environment variable reference

| Variable | Used by | Description |
|---|---|---|
| `OWNER_ADDRESS` | All deploy scripts | Governance multisig. Receives `Ownable2Step` ownership of all contracts. |
| `TREASURY_ADDRESS` | `DeployFeeManager`, `DeployAll` | Receives the protocol fee slice on every relay. |
| `RELAYER_ADDRESS` | `DeployDestinationBridge`, `DeployAll` | Off-chain EOA authorised to call `DestinationBridge.relay`. |
| `FEE_MANAGER_ADDRESS` | `DeployLiquidityPool`, `DeploySourceBridge` | Address of the deployed `FeeManager`. Not needed for `DeployAll`. |
| `TOKEN_REGISTRY_ADDRESS` | `DeploySourceBridge`, `DeployDestinationBridge` | Address of the deployed `TokenRegistry`. Not needed for `DeployAll`. |
| `LIQUIDITY_POOL_ADDRESS` | `DeployDestinationBridge` | Address of the deployed `LiquidityPool`. Not needed for `DeployAll`. |
| `BRIDGE_ADDRESS` | `DeployLiquidityPool` | Initial bridge address for `LiquidityPool`. Can be a placeholder; update with `setBridge` later. Not needed for `DeployAll`. |

`DeployAll.s.sol` and `RegisterTokens.s.sol` need only `OWNER_ADDRESS`, `TREASURY_ADDRESS`, and `RELAYER_ADDRESS` — all other addresses are resolved from `deployed.json` or derived at runtime.

---

## Key management

This project uses Foundry's encrypted keystore for all signing operations. Private keys are never written to disk in plaintext, never stored in `.env` files, and never passed as CLI arguments.

```bash
# Import a key (run once)
cast wallet import <account-name> --interactive

# List stored accounts
cast wallet list

# Use in any forge script or cast send
forge script ... --account <account-name>
cast send ... --account <account-name>
```

Foundry prompts for your keystore password at signing time. The encrypted keystore lives at `~/.foundry/keystores/`.

---

## Security

- Security contact: vokpukpan@gmail.com
- All contracts are unaudited. Do not deploy to mainnet without a professional security review.