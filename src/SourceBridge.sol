// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

/**
 * @title  SourceBridge
 * @notice Source-chain (Sepolia) entry point for the Aether Bridge protocol.
 *
 *   • Users call `depositETH` or `depositToken` to lock funds and initiate
 *     a cross-chain transfer.
 *   • Each deposit auto-increments a nonce and emits `DepositInitiated`.
 *     An off-chain relayer observes this event and calls `LiquidityPool.release`
 *     on the destination chain.
 *   • address(0) is the canonical sentinel for native ETH.
 *   • Token support is validated against a `TokenRegistry`.
 *   • Fees are computed (informatively) via `FeeManager`; actual deduction
 *     happens on the destination side inside `LiquidityPool.release`.
 *   • Owner (governance multisig) can pause deposits and recover stuck funds.
 *
 * @dev    ⚠️  This contract has NOT been audited. Do NOT deploy to mainnet
 *              without a professional security review.
 *
 * @dev    The absence of a `receive()` function is intentional. Any ETH sent
 *         directly to this contract — without going through `depositETH` — will
 *         revert. This ensures no ETH can enter the contract outside of the
 *         tracked deposit flow, keeping the escrow balance auditable at all times.
 *
 * @author Victor Okpukpan (https://x.com/victorokpukpan_)
 * @custom:security-contact vokpukpan@gmail.com
 */

import {Ownable2Step, Ownable}    from "@openzeppelin/contracts/access/Ownable2Step.sol";
import {Pausable}                  from "@openzeppelin/contracts/utils/Pausable.sol";
import {ReentrancyGuardTransient}  from "@openzeppelin/contracts/utils/ReentrancyGuardTransient.sol";
import {IERC20}                    from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20}                 from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";

import {TokenRegistry} from "src/TokenRegistry.sol";
import {FeeManager}    from "src/FeeManager.sol";

/*//////////////////////////////////////////////////////////////
                              EVENTS
//////////////////////////////////////////////////////////////*/

/// @notice Emitted once per deposit; consumed by the off-chain relayer.
/// @param token      Source-chain token address; address(0) = native ETH.
/// @param recipient  Destination-chain address that will receive the net amount.
/// @param nonce      Monotonically increasing deposit sequence number.
/// @param amount     Gross amount locked on the source chain.
/// @param fee        Total bridge fee (lpFee + protocolFee) to be deducted on destination.
/// @param depositor  Address that initiated the deposit.
event DepositInitiated(
    address indexed token,
    address indexed recipient,
    uint256 indexed nonce,
    uint256         amount,
    uint256         fee,
    address         depositor
);

/// @notice Emitted when the owner recovers stuck funds.
event FundsRecovered(address indexed token, address indexed to, uint256 amount);

/*//////////////////////////////////////////////////////////////
                             CONTRACT
//////////////////////////////////////////////////////////////*/

contract SourceBridge is Ownable2Step, Pausable, ReentrancyGuardTransient {
    using SafeERC20 for IERC20;

    /*//////////////////////////////////////////////////////////////
                          STATE VARIABLES
    //////////////////////////////////////////////////////////////*/

    /// @notice TokenRegistry consulted to validate supported tokens.
    TokenRegistry public immutable TOKEN_REGISTRY;

    /// @notice FeeManager consulted to quote relay fees in the event log.
    FeeManager public immutable FEE_MANAGER;

    /// @notice Monotonically increasing deposit counter; starts at 0, first deposit = 1.
    uint256 public nonce;

    /*//////////////////////////////////////////////////////////////
                              ERRORS
    //////////////////////////////////////////////////////////////*/

    error SourceBridge__ZeroAddress();
    error SourceBridge__ZeroAmount();
    error SourceBridge__TokenNotSupported(address token);
    error SourceBridge__ETHDepositMismatch();
    error SourceBridge__RecoveryFailed();

    /*//////////////////////////////////////////////////////////////
                            CONSTRUCTOR
    //////////////////////////////////////////////////////////////*/

    /// @param tokenRegistry_ Deployed TokenRegistry that lists supported tokens.
    /// @param feeManager_    Deployed FeeManager that computes bridge fees.
    /// @param owner_         Governance multisig; can pause, unpause, and recover funds.
    constructor(
        address tokenRegistry_,
        address feeManager_,
        address owner_
    ) Ownable(owner_) {
        if (tokenRegistry_ == address(0)) revert SourceBridge__ZeroAddress();
        if (feeManager_    == address(0)) revert SourceBridge__ZeroAddress();

        TOKEN_REGISTRY = TokenRegistry(tokenRegistry_);
        FEE_MANAGER    = FeeManager(feeManager_);
    }

    /*//////////////////////////////////////////////////////////////
                  USER-FACING STATE-CHANGING FUNCTIONS
    //////////////////////////////////////////////////////////////*/

    /// @notice Lock native ETH and initiate a cross-chain transfer.
    /// @dev    msg.value is the gross bridged amount; the relayer will net off
    ///         the fee when calling `LiquidityPool.release` on destination.
    /// @param  recipient  Destination-chain address that will receive the net amount.
    function depositETH(address recipient)
        external
        payable
        nonReentrant
        whenNotPaused
    {
        // Input checks — revert as early as possible (Rule 18).
        if (recipient == address(0)) revert SourceBridge__ZeroAddress();
        if (msg.value == 0)         revert SourceBridge__ZeroAmount();
        if (!TOKEN_REGISTRY.isSupported(address(0)))
            revert SourceBridge__TokenNotSupported(address(0));

        (uint256 lpFee, uint256 protocolFee) = FEE_MANAGER.calculateFee(msg.value);

        uint256 depositNonce = ++nonce;

        emit DepositInitiated(
            address(0),
            recipient,
            depositNonce,
            msg.value,
            lpFee + protocolFee,
            msg.sender
        );
    }

    /// @notice Lock ERC-20 tokens and initiate a cross-chain transfer.
    /// @dev    Caller must approve this contract for at least `amount` before calling.
    ///         Sending ETH alongside an ERC-20 deposit is rejected.
    /// @param  token      Source-chain ERC-20 address. Must NOT be address(0).
    /// @param  recipient  Destination-chain address that will receive the net amount.
    /// @param  amount     Gross token amount to bridge.
    function depositToken(address token, address recipient, uint256 amount)
        external
        nonReentrant
        whenNotPaused
    {
        // Input checks — cheapest checks first (Rule 18).
        if (token     == address(0)) revert SourceBridge__ZeroAddress();
        if (recipient == address(0)) revert SourceBridge__ZeroAddress();
        if (amount    == 0)          revert SourceBridge__ZeroAmount();
        if (!TOKEN_REGISTRY.isSupported(token))
            revert SourceBridge__TokenNotSupported(token);

        // Pull tokens from sender into this contract (bridge escrow).
        IERC20(token).safeTransferFrom(msg.sender, address(this), amount);

        (uint256 lpFee, uint256 protocolFee) = FEE_MANAGER.calculateFee(amount);

        uint256 depositNonce = ++nonce;

        emit DepositInitiated(
            token,
            recipient,
            depositNonce,
            amount,
            lpFee + protocolFee,
            msg.sender
        );
    }

    /// @notice Pause all deposit functions.
    function pause() external onlyOwner {
        _pause();
    }

    /// @notice Unpause all deposit functions.
    function unpause() external onlyOwner {
        _unpause();
    }

    /// @notice Recover ETH or ERC-20 tokens that are stuck in this contract.
    /// @dev    Safety valve for tokens accidentally sent outside of the normal deposit
    ///         flow. Does not affect correctly initiated in-flight bridge transfers.
    ///         Use with caution: the owner is responsible for not recovering
    ///         legitimately escrowed user funds.
    /// @param  token   Token to recover; address(0) = native ETH.
    /// @param  to      Recipient of the recovered funds. Must not be address(0).
    /// @param  amount  Amount to transfer.
    function recoverFunds(address token, address to, uint256 amount) external onlyOwner {
        if (to     == address(0)) revert SourceBridge__ZeroAddress();
        if (amount == 0)          revert SourceBridge__ZeroAmount();

        if (token == address(0)) {
            (bool ok,) = to.call{value: amount}("");
            if (!ok) revert SourceBridge__RecoveryFailed();
        } else {
            IERC20(token).safeTransfer(to, amount);
        }

        emit FundsRecovered(token, to, amount);
    }
}
