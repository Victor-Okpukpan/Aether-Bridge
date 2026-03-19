// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

/**
 * @title  FeeManager
 * @notice Calculates and splits Aether Bridge relay fees.
 *
 *   • Fee rate is expressed in basis points (1 bp = 0.01 %).
 *   • Default fee rate : 5 bps (0.05 %).
 *   • Default LP split : 80 % of collected fee.
 *   • Default protocol  : 20 % of collected fee → treasury address.
 *
 * Bounds enforced by the owner-restricted setters:
 *   • feeRateBps   : [0, MAX_FEE_BPS]    (hard cap: 100 bps = 1 %)
 *   • lpShareBps   : [0, BPS_DENOMINATOR] (0–100 %, protocol share is the complement)
 *   • treasury     : non-zero address
 *
 * @author Victor Okpukpan (https://x.com/victorokpukpan_)
 * @custom:security-contact vokpukpan@gmail.com
 */

import {Ownable2Step, Ownable} from "@openzeppelin/contracts/access/Ownable2Step.sol";

/*//////////////////////////////////////////////////////////////
                             CONTRACT
//////////////////////////////////////////////////////////////*/

contract FeeManager is Ownable2Step {
    /*//////////////////////////////////////////////////////////////
                          STATE VARIABLES
    //////////////////////////////////////////////////////////////*/

    /// @dev Denominator for basis-point arithmetic (100 % = 10 000 bps).
    uint256 public constant BPS_DENOMINATOR = 10_000;

    /// @dev Hard cap on the relay fee rate: 100 bps = 1 %.
    uint256 public constant MAX_FEE_BPS = 100;

    /// @notice Relay fee charged on bridged amount, in basis points.
    uint256 public feeRateBps;

    /// @notice Share of the collected fee routed to LPs, in basis points.
    ///         Protocol (treasury) share = BPS_DENOMINATOR - lpShareBps.
    uint256 public lpShareBps;

    /// @notice Address that receives the protocol portion of every fee.
    address public treasury;

    /*//////////////////////////////////////////////////////////////
                              EVENTS
    //////////////////////////////////////////////////////////////*/

    event FeeRateUpdated(uint256 previousFeeRateBps, uint256 newFeeRateBps);
    event LpShareUpdated(uint256 previousLpShareBps, uint256 newLpShareBps);
    event TreasuryUpdated(address indexed previousTreasury, address indexed newTreasury);

    /*//////////////////////////////////////////////////////////////
                              ERRORS
    //////////////////////////////////////////////////////////////*/

    error FeeManager__ZeroAddress();
    error FeeManager__FeeRateTooHigh(uint256 requested, uint256 max);
    error FeeManager__InvalidLpShare(uint256 requested, uint256 max);

    /*//////////////////////////////////////////////////////////////
                            CONSTRUCTOR
    //////////////////////////////////////////////////////////////*/

    /// @param treasury_ Address that receives the protocol fee slice.
    /// @param owner_    Address that can update fee parameters (governance / multisig).
    constructor(address treasury_, address owner_) Ownable(owner_) {
        if (treasury_ == address(0)) revert FeeManager__ZeroAddress();

        treasury   = treasury_;
        feeRateBps = 5;      // 0.05 %
        lpShareBps = 8_000;  // 80 %

        emit TreasuryUpdated(address(0), treasury_);
        emit FeeRateUpdated(0, 5);
        emit LpShareUpdated(0, 8_000);
    }

    /*//////////////////////////////////////////////////////////////
                  USER-FACING STATE-CHANGING FUNCTIONS
    //////////////////////////////////////////////////////////////*/

    /// @notice Updates the relay fee rate.
    /// @param  newFeeRateBps New fee in basis points; must be ≤ MAX_FEE_BPS.
    function setFeeRate(uint256 newFeeRateBps) external onlyOwner {
        if (newFeeRateBps > MAX_FEE_BPS) {
            revert FeeManager__FeeRateTooHigh(newFeeRateBps, MAX_FEE_BPS);
        }
        emit FeeRateUpdated(feeRateBps, newFeeRateBps);
        feeRateBps = newFeeRateBps;
    }

    /// @notice Updates the LP share of the collected fee.
    /// @param  newLpShareBps LP's cut in basis points (0–10 000).
    function setLpShare(uint256 newLpShareBps) external onlyOwner {
        if (newLpShareBps > BPS_DENOMINATOR) {
            revert FeeManager__InvalidLpShare(newLpShareBps, BPS_DENOMINATOR);
        }
        emit LpShareUpdated(lpShareBps, newLpShareBps);
        lpShareBps = newLpShareBps;
    }

    /// @notice Updates the treasury address.
    /// @param  newTreasury Must be a non-zero address.
    function setTreasury(address newTreasury) external onlyOwner {
        if (newTreasury == address(0)) revert FeeManager__ZeroAddress();
        emit TreasuryUpdated(treasury, newTreasury);
        treasury = newTreasury;
    }

    /*//////////////////////////////////////////////////////////////
                  USER-FACING READ-ONLY FUNCTIONS
    //////////////////////////////////////////////////////////////*/

    /// @notice Computes the LP fee and protocol fee for a given `amount`.
    /// @param  amount       Gross bridged amount (in the token's native decimals).
    /// @return lpFee        Portion of the fee distributed to liquidity providers.
    /// @return protocolFee  Portion of the fee sent to the treasury.
    ///
    /// @dev    totalFee    = amount * feeRateBps / BPS_DENOMINATOR
    ///         lpFee       = totalFee * lpShareBps / BPS_DENOMINATOR
    ///         protocolFee = totalFee - lpFee   (avoids rounding dust going missing)
    function calculateFee(uint256 amount)
        external
        view
        returns (uint256 lpFee, uint256 protocolFee)
    {
        uint256 totalFee = (amount * feeRateBps) / BPS_DENOMINATOR;
        lpFee       = (totalFee * lpShareBps) / BPS_DENOMINATOR;
        protocolFee = totalFee - lpFee;
    }

    /// @notice Convenience accessor: returns the protocol (treasury) share in bps.
    function protocolShareBps() external view returns (uint256 protocolShare) {
        protocolShare = BPS_DENOMINATOR - lpShareBps;
    }
}
