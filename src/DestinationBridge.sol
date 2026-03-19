// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

/**
 * @title  DestinationBridge
 * @notice Destination-chain (Base Sepolia) settlement contract for the Aether Bridge.
 *
 *   • A trusted off-chain relayer calls `relay` once per source-chain deposit.
 *   • Each source-chain nonce is permanently marked as processed before any
 *     external call is made, preventing double-relay (CEI pattern).
 *   • The source token address is resolved to its destination-chain equivalent
 *     via a `TokenRegistry`, then `LiquidityPool.release` settles the funds.
 *   • The owner (governance multisig) may rotate the relayer address at any time.
 *
 * @dev    ⚠️  This contract has NOT been audited. Do NOT deploy to mainnet
 *              without a professional security review.
 *
 * @author Victor Okpukpan (https://x.com/victorokpukpan_)
 * @custom:security-contact vokpukpan@gmail.com
 */

import {Ownable2Step, Ownable}   from "@openzeppelin/contracts/access/Ownable2Step.sol";
import {ReentrancyGuardTransient} from "@openzeppelin/contracts/utils/ReentrancyGuardTransient.sol";

import {TokenRegistry} from "src/TokenRegistry.sol";
import {LiquidityPool} from "src/LiquidityPool.sol";

/*//////////////////////////////////////////////////////////////
                              EVENTS
//////////////////////////////////////////////////////////////*/

/// @notice Emitted once per successfully relayed deposit.
/// @param token       Destination-chain token address; address(0) = native ETH.
/// @param recipient   Address that received the net bridged amount.
/// @param nonce       Source-chain deposit nonce, guaranteed to be unique per relay.
/// @param amount      Gross amount passed to LiquidityPool.release (fee deducted inside pool).
/// @param sourceTxHash Transaction hash of the source-chain DepositInitiated event.
event RelayCompleted(
    address indexed token,
    address indexed recipient,
    uint256 indexed nonce,
    uint256         amount,
    bytes32         sourceTxHash
);

/// @notice Emitted when the owner updates the relayer address.
event RelayerUpdated(address indexed previousRelayer, address indexed newRelayer);

/*//////////////////////////////////////////////////////////////
                             CONTRACT
//////////////////////////////////////////////////////////////*/

contract DestinationBridge is Ownable2Step, ReentrancyGuardTransient {

    /*//////////////////////////////////////////////////////////////
                          STATE VARIABLES
    //////////////////////////////////////////////////////////////*/

    /// @notice TokenRegistry that maps source-chain tokens to destination-chain tokens.
    TokenRegistry public immutable TOKEN_REGISTRY;

    /// @notice LiquidityPool that holds destination-chain reserves and settles transfers.
    LiquidityPool public immutable LIQUIDITY_POOL;

    /// @notice Sole address authorised to call `relay`.
    address public relayer;

    /// @notice source-chain nonce → has this deposit already been relayed?
    mapping(uint256 => bool) public processedNonces;

    /*//////////////////////////////////////////////////////////////
                              ERRORS
    //////////////////////////////////////////////////////////////*/

    error DestinationBridge__ZeroAddress();
    error DestinationBridge__ZeroAmount();
    error DestinationBridge__NotRelayer(address caller);
    error DestinationBridge__NonceAlreadyProcessed(uint256 nonce);

    /*//////////////////////////////////////////////////////////////
                             MODIFIERS
    //////////////////////////////////////////////////////////////*/

    modifier onlyRelayer() {
        _onlyRelayer();
        _;
    }

    /*//////////////////////////////////////////////////////////////
                            CONSTRUCTOR
    //////////////////////////////////////////////////////////////*/

    /// @param tokenRegistry_  Deployed TokenRegistry (destination-chain instance).
    /// @param liquidityPool_  Deployed LiquidityPool that will settle funds.
    /// @param relayer_        Initial off-chain relayer address.
    /// @param owner_          Governance multisig; can rotate the relayer.
    constructor(
        address tokenRegistry_,
        address liquidityPool_,
        address relayer_,
        address owner_
    ) Ownable(owner_) {
        if (tokenRegistry_ == address(0)) revert DestinationBridge__ZeroAddress();
        if (liquidityPool_  == address(0)) revert DestinationBridge__ZeroAddress();
        if (relayer_        == address(0)) revert DestinationBridge__ZeroAddress();

        TOKEN_REGISTRY = TokenRegistry(tokenRegistry_);
        LIQUIDITY_POOL  = LiquidityPool(payable(liquidityPool_));
        relayer         = relayer_;

        emit RelayerUpdated(address(0), relayer_);
    }

    /*//////////////////////////////////////////////////////////////
                  USER-FACING STATE-CHANGING FUNCTIONS
    //////////////////////////////////////////////////////////////*/

    /// @notice Settle a cross-chain transfer on the destination chain.
    /// @dev    Enforces the CEI (Checks-Effects-Interactions) pattern:
    ///         the nonce is marked processed before any external call,
    ///         making double-relay impossible even under reentrancy.
    ///
    /// @dev    Off-chain relayer note: always call `isProcessed(nonce)` before
    ///         submitting this transaction. If the nonce is already processed the
    ///         call will revert with `DestinationBridge__NonceAlreadyProcessed`,
    ///         wasting the gas used for the transaction.
    ///
    /// @param  sourceToken   Source-chain token address (address(0) = native ETH).
    ///                       Used to look up the destination token in TokenRegistry.
    /// @param  recipient     Destination-chain address that receives the net amount.
    /// @param  amount        Gross bridged amount; fee is deducted inside LiquidityPool.
    /// @param  nonce         Source-chain deposit nonce (must be unique).
    /// @param  sourceTxHash  Transaction hash of the DepositInitiated event on source chain.
    function relay(
        address sourceToken,
        address recipient,
        uint256 amount,
        uint256 nonce,
        bytes32 sourceTxHash
    ) external nonReentrant onlyRelayer {
        // ── Checks ────────────────────────────────────────────────────────────
        if (recipient == address(0))       revert DestinationBridge__ZeroAddress();
        if (amount    == 0)                revert DestinationBridge__ZeroAmount();
        if (processedNonces[nonce])        revert DestinationBridge__NonceAlreadyProcessed(nonce);

        // ── Effects ───────────────────────────────────────────────────────────
        // Mark nonce before any external call — prevents double-relay under reentry.
        processedNonces[nonce] = true;

        // ── Interactions ──────────────────────────────────────────────────────
        // Resolve destination token; reverts with TokenRegistry__TokenNotRegistered
        // if the source token has no mapping on this chain.
        address destToken = TOKEN_REGISTRY.getDestToken(sourceToken);

        // Settle: pool sends netAmount to recipient and handles fee accounting.
        LIQUIDITY_POOL.release(destToken, recipient, amount);

        emit RelayCompleted(destToken, recipient, nonce, amount, sourceTxHash);
    }

    /// @notice Replace the relayer address.
    /// @param  newRelayer Non-zero address of the new relayer.
    function setRelayer(address newRelayer) external onlyOwner {
        if (newRelayer == address(0)) revert DestinationBridge__ZeroAddress();
        emit RelayerUpdated(relayer, newRelayer);
        relayer = newRelayer;
    }

    /*//////////////////////////////////////////////////////////////
                  USER-FACING READ-ONLY FUNCTIONS
    //////////////////////////////////////////////////////////////*/

    /// @notice Returns true if `nonce` has already been relayed.
    function isProcessed(uint256 nonce) external view returns (bool processed) {
        processed = processedNonces[nonce];
    }

    /*//////////////////////////////////////////////////////////////
                  INTERNAL READ-ONLY FUNCTIONS
    //////////////////////////////////////////////////////////////*/

    /// @dev Reverts when the caller is not the designated relayer.
    ///      Extracted from the modifier to reduce bytecode duplication (Rule 30).
    function _onlyRelayer() internal view {
        if (msg.sender != relayer) revert DestinationBridge__NotRelayer(msg.sender);
    }
}
