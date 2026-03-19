// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

/**
 * @title  LiquidityPool
 * @notice Single-contract liquidity hub for the Aether Bridge protocol.
 *
 *   • Holds native ETH and ERC-20 reserves, one pool per token.
 *   • Share-based accounting: LP token price = reserve / totalSupply.
 *     As LP fees accumulate in the reserve the price rises monotonically.
 *   • Deploys a fresh AetherLPToken for every token registered by the owner.
 *   • Liquidity providers call `deposit` / `withdraw` to enter or exit.
 *   • The bridge contract calls `release` to pay out cross-chain transfers:
 *       – net amount   → recipient
 *       – protocol fee → treasury (via FeeManager)
 *       – LP fee       → stays in reserve, raising the exchange rate
 *
 * @author Victor Okpukpan (https://x.com/victorokpukpan_)
 * @custom:security-contact vokpukpan@gmail.com
 */

import {Ownable2Step, Ownable} from "@openzeppelin/contracts/access/Ownable2Step.sol";
import {ReentrancyGuard}       from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {IERC20}                from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20}             from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";

import {AetherLPToken} from "src/AetherLPToken.sol";
import {FeeManager}    from "src/FeeManager.sol";

/// @dev Canonical sentinel used as `underlyingAsset` in the ETH LP token.
///      AetherLPToken rejects address(0), so we use the well-known ETH pseudo-address.
address constant ETH_SENTINEL = 0xEeeeeEeeeEeEeeEeEeEeeEEEeeeeEeeeeeeeEEeE;

contract LiquidityPool is Ownable2Step, ReentrancyGuard {
    using SafeERC20 for IERC20;

    /*//////////////////////////////////////////////////////////////
                         TYPE DECLARATIONS
    //////////////////////////////////////////////////////////////*/

    /// @dev Storage layout — 2 slots per pool entry.
    ///      address (20 B) + uint128 (16 B) = 36 B > 32 B, so two slots are required.
    ///      uint128 reserve supports up to ~3.4 × 10^38 units, covering any realistic
    ///      token supply even at 18-decimal granularity.
    struct PoolInfo {
        address lpToken;  // slot 0 — address of the deployed AetherLPToken
        uint128 reserve;  // slot 1 — tracked reserve (not reliant on raw balance)
    }

    /*//////////////////////////////////////////////////////////////
                          STATE VARIABLES
    //////////////////////////////////////////////////////////////*/

    /// @notice Deployed FeeManager that computes LP and protocol fees.
    FeeManager public immutable FEE_MANAGER;

    /// @notice Bridge contract authorised to call `release`.
    address public bridge;

    /// @dev token → PoolInfo  (address(0) represents native ETH)
    mapping(address => PoolInfo) private _pools;

    /*//////////////////////////////////////////////////////////////
                              EVENTS
    //////////////////////////////////////////////////////////////*/

    event PoolRegistered(
        address indexed token,
        address indexed lpToken
    );
    event Deposited(
        address indexed token,
        address indexed provider,
        uint256 amount,
        uint256 shares
    );
    event Withdrawn(
        address indexed token,
        address indexed provider,
        uint256 shares,
        uint256 amount
    );
    event Released(
        address indexed token,
        address indexed recipient,
        uint256 netAmount,
        uint256 lpFee,
        uint256 protocolFee
    );
    event BridgeUpdated(
        address indexed previousBridge,
        address indexed newBridge
    );

    /*//////////////////////////////////////////////////////////////
                              ERRORS
    //////////////////////////////////////////////////////////////*/

    error LiquidityPool__ZeroAddress();
    error LiquidityPool__ZeroAmount();
    error LiquidityPool__PoolAlreadyRegistered(address token);
    error LiquidityPool__TokenNotSupported(address token);
    error LiquidityPool__InsufficientReserve(uint256 available, uint256 required);
    error LiquidityPool__InsufficientShares(uint256 shares, uint256 totalSupply);
    error LiquidityPool__NotBridge(address caller);
    error LiquidityPool__ETHTransferFailed();
    error LiquidityPool__ReserveOverflow();
    error LiquidityPool__ETHValueMismatch();
    error LiquidityPool__ZeroShares();
    /// @dev Reverts any plain ETH transfer that bypasses `deposit`.
    ///      All ETH must enter through `deposit` so the tracked reserve
    ///      stays in sync with the contract's actual balance.
    error LiquidityPool__DirectETHNotAllowed();

    /*//////////////////////////////////////////////////////////////
                            MODIFIERS
    //////////////////////////////////////////////////////////////*/

    modifier onlyBridge() {
        _onlyBridge();
        _;
    }

    /*//////////////////////////////////////////////////////////////
                            CONSTRUCTOR
    //////////////////////////////////////////////////////////////*/

    /// @param feeManager_  Address of the deployed FeeManager.
    /// @param bridge_      Initial bridge contract authorised to call `release`.
    /// @param owner_       Governance multisig that administers the pool.
    constructor(
        address feeManager_,
        address bridge_,
        address owner_
    ) Ownable(owner_) {
        if (feeManager_ == address(0)) revert LiquidityPool__ZeroAddress();
        if (bridge_     == address(0)) revert LiquidityPool__ZeroAddress();

        FEE_MANAGER = FeeManager(feeManager_);
        bridge     = bridge_;

        emit BridgeUpdated(address(0), bridge_);
    }

    /*//////////////////////////////////////////////////////////////
                              RECEIVE
    //////////////////////////////////////////////////////////////*/

    /// @dev Reverts all direct ETH transfers. All ETH must enter through `deposit`
    ///      so the tracked reserve stays in sync with the actual contract balance.
    receive() external payable {
        revert LiquidityPool__DirectETHNotAllowed();
    }

    /*//////////////////////////////////////////////////////////////
               USER-FACING STATE-CHANGING FUNCTIONS
    //////////////////////////////////////////////////////////////*/

    /// @notice Register a new token pool and deploy its LP token.
    /// @dev    Only callable by the owner (governance multisig).
    ///         Deploys a fresh AetherLPToken with this contract as the minter
    ///         and `msg.sender` (owner) as the LP token owner.
    /// @param  token       Source-chain token; use address(0) for native ETH.
    /// @param  lpName      ERC-20 name for the new LP token (e.g. "Aether ETH LP").
    /// @param  lpSymbol    ERC-20 symbol for the new LP token (e.g. "aETH-LP").
    /// @param  lpDecimals  Decimal precision of the underlying asset (e.g. 18 for ETH, 6 for USDC).
    ///                     Passed directly to AetherLPToken so LP share accounting matches the asset.
    function registerToken(
        address token,
        string calldata lpName,
        string calldata lpSymbol,
        uint8  lpDecimals
    ) external onlyOwner {
        PoolInfo storage pool = _pools[token];
        if (pool.lpToken != address(0)) revert LiquidityPool__PoolAlreadyRegistered(token);

        // AetherLPToken requires underlyingAsset != address(0).
        // For native ETH we use the canonical ETH pseudo-address as the sentinel.
        address underlying = token == address(0) ? ETH_SENTINEL : token;

        AetherLPToken lp = new AetherLPToken(
            lpName,
            lpSymbol,
            lpDecimals,
            underlying,
            address(this), // minter = this pool contract
            msg.sender     // owner  = governance (can reassign minter later)
        );

        pool.lpToken = address(lp);

        emit PoolRegistered(token, address(lp));
    }

    /// @notice Deposit `token` liquidity and receive LP shares in return.
    /// @dev    For native ETH: pass token = address(0) and send ETH via msg.value == amount.
    ///         For ERC-20: approve this contract first; msg.value must be 0.
    ///
    ///         Exchange rate (first deposit):  shares = amount  (1 : 1 seed ratio).
    ///         Exchange rate (subsequent):     shares = amount × totalSupply / reserve.
    ///
    /// @param  token   Token to deposit; address(0) = native ETH.
    /// @param  amount  Quantity of tokens to deposit.
    function deposit(address token, uint256 amount) external payable nonReentrant {
        if (amount == 0) revert LiquidityPool__ZeroAmount();

        PoolInfo storage pool = _pools[token];
        if (pool.lpToken == address(0)) revert LiquidityPool__TokenNotSupported(token);

        // Validate and pull funds --------------------------------------------
        if (token == address(0)) {
            if (msg.value != amount) revert LiquidityPool__ETHValueMismatch();
        } else {
            // Reject accidental ETH attached to an ERC-20 deposit.
            if (msg.value != 0) revert LiquidityPool__ETHValueMismatch();
            IERC20(token).safeTransferFrom(msg.sender, address(this), amount);
        }

        // Compute shares -----------------------------------------------------
        AetherLPToken lp   = AetherLPToken(pool.lpToken);
        uint256 totalSupply = lp.totalSupply();
        uint256 prevReserve = pool.reserve;

        // If no shares exist yet — or reserve has been fully drained —
        // bootstrap at 1 share per token unit to preserve precision.
        uint256 shares = (totalSupply == 0 || prevReserve == 0)
            ? amount
            : (amount * totalSupply) / prevReserve;

        if (shares == 0) revert LiquidityPool__ZeroShares();

        // Update state (effects before interactions) -------------------------
        uint256 newReserve = prevReserve + amount;
        if (newReserve > type(uint128).max) revert LiquidityPool__ReserveOverflow();
        // casting to 'uint128' is safe because we checked against type(uint128).max above
        // forge-lint: disable-next-line(unsafe-typecast)
        pool.reserve = uint128(newReserve);

        lp.mint(msg.sender, shares);

        emit Deposited(token, msg.sender, amount, shares);
    }

    /// @notice Redeem `shares` LP tokens and receive the proportional underlying amount.
    /// @dev    amount = shares × reserve / totalSupply
    /// @param  token   Token pool to withdraw from; address(0) = native ETH.
    /// @param  shares  Quantity of LP shares to burn.
    function withdraw(address token, uint256 shares) external nonReentrant {
        if (shares == 0) revert LiquidityPool__ZeroAmount();

        PoolInfo storage pool = _pools[token];
        if (pool.lpToken == address(0)) revert LiquidityPool__TokenNotSupported(token);

        AetherLPToken lp    = AetherLPToken(pool.lpToken);
        uint256 totalSupply  = lp.totalSupply();
        uint256 prevReserve  = pool.reserve;

        if (shares > totalSupply) {
            revert LiquidityPool__InsufficientShares(shares, totalSupply);
        }

        uint256 amount = (shares * prevReserve) / totalSupply;
        if (amount == 0) revert LiquidityPool__ZeroAmount();

        // Effects before interactions (CEI) ----------------------------------
        lp.burn(msg.sender, shares);
        // casting to 'uint128' is safe because amount <= prevReserve (checked above) and prevReserve fits uint128
        // forge-lint: disable-next-line(unsafe-typecast)
        pool.reserve = uint128(prevReserve - amount);

        // Interaction --------------------------------------------------------
        _transferOut(token, msg.sender, amount);

        emit Withdrawn(token, msg.sender, shares, amount);
    }

    /// @notice Send a cross-chain bridged amount to `recipient`, deducting fees.
    /// @dev    Callable only by the designated bridge contract.
    ///
    ///         Fee split (via FeeManager):
    ///           • LP fee       — remains in the pool reserve, raising LP token price.
    ///           • Protocol fee — forwarded to the treasury address from FeeManager.
    ///
    ///         reserve decreases by (grossAmount − lpFee), i.e. netAmount + protocolFee.
    ///
    /// @param  token        Token to release; address(0) = native ETH.
    /// @param  recipient    Address that receives the net bridged amount.
    /// @param  grossAmount  Total amount before fee deduction.
    function release(
        address token,
        address recipient,
        uint256 grossAmount
    ) external nonReentrant onlyBridge {
        if (recipient    == address(0)) revert LiquidityPool__ZeroAddress();
        if (grossAmount  == 0)          revert LiquidityPool__ZeroAmount();

        PoolInfo storage pool = _pools[token];
        if (pool.lpToken == address(0)) revert LiquidityPool__TokenNotSupported(token);

        uint256 prevReserve = pool.reserve;
        if (grossAmount > prevReserve) {
            revert LiquidityPool__InsufficientReserve(prevReserve, grossAmount);
        }

        // Calculate fee split ------------------------------------------------
        (uint256 lpFee, uint256 protocolFee) = FEE_MANAGER.calculateFee(grossAmount);
        uint256 netAmount = grossAmount - lpFee - protocolFee;

        // Effects: LP fee stays in reserve; deduct only what leaves the pool --
        // new reserve = prevReserve - netAmount - protocolFee
        //             = prevReserve - (grossAmount - lpFee)
        // casting to 'uint128' is safe because (netAmount + protocolFee) <= grossAmount <= prevReserve which fits uint128
        // forge-lint: disable-next-line(unsafe-typecast)
        pool.reserve = uint128(prevReserve - netAmount - protocolFee);

        // Cache treasury before external calls --------------------------------
        address treasury = FEE_MANAGER.treasury();

        // Interactions -------------------------------------------------------
        _transferOut(token, recipient, netAmount);

        if (protocolFee > 0) {
            _transferOut(token, treasury, protocolFee);
        }

        emit Released(token, recipient, netAmount, lpFee, protocolFee);
    }

    /// @notice Update the bridge address authorised to call `release`.
    /// @param  newBridge Non-zero address of the replacement bridge contract.
    function setBridge(address newBridge) external onlyOwner {
        if (newBridge == address(0)) revert LiquidityPool__ZeroAddress();
        emit BridgeUpdated(bridge, newBridge);
        bridge = newBridge;
    }

    /*//////////////////////////////////////////////////////////////
              USER-FACING READ-ONLY FUNCTIONS
    //////////////////////////////////////////////////////////////*/

    /// @notice Returns the LP token address for `token`, or address(0) if not registered.
    function lpToken(address token) external view returns (address) {
        return _pools[token].lpToken;
    }

    /// @notice Returns the current tracked reserve for `token`.
    function reserve(address token) external view returns (uint256) {
        return _pools[token].reserve;
    }

    /// @notice LP token exchange rate: underlying units redeemable per 1e18 shares.
    /// @dev    rate = reserve × 1e18 / totalSupply.
    ///         Returns 0 when the pool has no LP shares outstanding.
    function exchangeRate(address token) external view returns (uint256 rate) {
        PoolInfo storage pool = _pools[token];
        if (pool.lpToken == address(0)) return 0;

        uint256 supply = AetherLPToken(pool.lpToken).totalSupply();
        if (supply == 0) return 0;

        rate = (uint256(pool.reserve) * 1e18) / supply;
    }

    /// @notice Returns the reserve, LP token address, and exchange rate for `token` in one call.
    /// @dev    Convenience aggregator that saves three separate view calls from off-chain clients.
    ///         Uses the same rate formula as `exchangeRate`: rate = reserve × 1e18 / totalSupply.
    ///         All fields return zero / address(0) for unregistered tokens.
    /// @return tokenReserve  Current tracked reserve for `token`.
    /// @return tokenLpToken  Address of the deployed AetherLPToken, or address(0) if not registered.
    /// @return rate          Exchange rate (underlying units per 1e18 shares), or 0 if no supply.
    function poolInfo(address token)
        external
        view
        returns (uint256 tokenReserve, address tokenLpToken, uint256 rate)
    {
        PoolInfo storage pool = _pools[token];
        tokenReserve = pool.reserve;
        tokenLpToken = pool.lpToken;
        if (pool.lpToken != address(0)) {
            uint256 supply = AetherLPToken(pool.lpToken).totalSupply();
            if (supply > 0) {
                rate = (uint256(pool.reserve) * 1e18) / supply;
            }
        }
    }

    /*//////////////////////////////////////////////////////////////
              INTERNAL STATE-CHANGING FUNCTIONS
    //////////////////////////////////////////////////////////////*/

    /// @dev Sends `amount` of `token` to `to`.
    ///      For ETH: uses a low-level call (reverts on failure).
    ///      For ERC-20: uses SafeERC20.safeTransfer.
    function _transferOut(address token, address to, uint256 amount) internal {
        if (token == address(0)) {
            (bool ok,) = to.call{value: amount}("");
            if (!ok) revert LiquidityPool__ETHTransferFailed();
        } else {
            IERC20(token).safeTransfer(to, amount);
        }
    }

    /*//////////////////////////////////////////////////////////////
              INTERNAL READ-ONLY FUNCTIONS
    //////////////////////////////////////////////////////////////*/

    /// @dev Reverts when the caller is not the designated bridge.
    ///      Extracted from the modifier to reduce bytecode duplication.
    function _onlyBridge() internal view {
        if (msg.sender != bridge) revert LiquidityPool__NotBridge(msg.sender);
    }
}
