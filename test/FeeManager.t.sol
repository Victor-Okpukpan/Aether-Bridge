// SPDX-License-Identifier: MIT
pragma solidity >=0.8.24;

import {Test}                                                                          from "forge-std/Test.sol";
import {FeeManager} from "src/FeeManager.sol";

/// @notice Tests for FeeManager.
///         Branching tree: test/FeeManager.tree
contract FeeManagerTest is Test {
    /*//////////////////////////////////////////////////////////////
                              STATE
    //////////////////////////////////////////////////////////////*/

    FeeManager internal fm;

    address internal owner    = makeAddr("owner");
    address internal treasury = makeAddr("treasury");
    address internal stranger = makeAddr("stranger");
    address internal newTreas = makeAddr("newTreasury");

    /*//////////////////////////////////////////////////////////////
                              SETUP
    //////////////////////////////////////////////////////////////*/

    function setUp() public {
        fm = new FeeManager(treasury, owner);
    }

    /*//////////////////////////////////////////////////////////////
                     MODIFIERS (BRANCHING TREE NODES)
    //////////////////////////////////////////////////////////////*/

    modifier givenFeeRateIs(uint256 rate) {
        vm.prank(owner);
        fm.setFeeRate(rate);
        _;
    }

    modifier givenLpShareIs(uint256 share) {
        vm.prank(owner);
        fm.setLpShare(share);
        _;
    }

    /*//////////////////////////////////////////////////////////////
                           CONSTRUCTOR
    //////////////////////////////////////////////////////////////*/

    // when treasury_ is address(0) → it should revert
    function test_RevertWhen_ZeroTreasury() public {
        vm.expectRevert(FeeManager.FeeManager__ZeroAddress.selector);
        new FeeManager(address(0), owner);
    }

    // when treasury_ is non-zero → it should set initial state correctly
    function test_Constructor_SetsInitialState() public view {
        assertEq(fm.feeRateBps(),       5);
        assertEq(fm.lpShareBps(),       8_000);
        assertEq(fm.treasury(),         treasury);
        assertEq(fm.owner(),            owner);
        assertEq(fm.protocolShareBps(), 2_000);
        assertEq(fm.BPS_DENOMINATOR(),  10_000);
        assertEq(fm.MAX_FEE_BPS(),      100);
    }

    /*//////////////////////////////////////////////////////////////
                         calculateFee
    //////////////////////////////////////////////////////////////*/

    // when amount is 0 → it should return (0, 0)
    function test_CalculateFee_ZeroAmount() public view {
        (uint256 lp, uint256 proto) = fm.calculateFee(0);
        assertEq(lp,    0);
        assertEq(proto, 0);
    }

    // when feeRateBps is 0 → it should return (0, 0)
    function test_CalculateFee_ZeroFeeRate()
        public
        givenFeeRateIs(0)
    {
        (uint256 lp, uint256 proto) = fm.calculateFee(1_000_000e18);
        assertEq(lp,    0);
        assertEq(proto, 0);
    }

    // when lpShareBps is 10_000 → all fee goes to LPs
    function test_CalculateFee_FullLpShare()
        public
        givenLpShareIs(10_000)
    {
        (uint256 lp, uint256 proto) = fm.calculateFee(1_000_000e18);
        assertEq(proto, 0);
        assertEq(lp,    500e18);
    }

    // when lpShareBps is 0 → all fee goes to protocol
    function test_CalculateFee_ZeroLpShare()
        public
        givenLpShareIs(0)
    {
        (uint256 lp, uint256 proto) = fm.calculateFee(1_000_000e18);
        assertEq(lp,    0);
        assertEq(proto, 500e18);
    }

    /// @dev 1_000_000e18 @ 5 bps → totalFee = 500e18
    ///      lpFee = 500e18 * 8000 / 10000 = 400e18
    ///      protocolFee = 500e18 - 400e18 = 100e18
    function test_CalculateFee_DefaultParams() public view {
        (uint256 lp, uint256 proto) = fm.calculateFee(1_000_000e18);

        assertEq(lp,         400e18);
        assertEq(proto,      100e18);
        assertEq(lp + proto, 500e18);
    }

    // no dust: lpFee + protocolFee == totalFee for odd amounts
    function test_CalculateFee_NoFeesDust() public view {
        uint256 amount = 3;
        (uint256 lp, uint256 proto) = fm.calculateFee(amount);
        // totalFee = 3 * 5 / 10_000 = 0 (integer division)
        assertEq(lp + proto, (amount * fm.feeRateBps()) / fm.BPS_DENOMINATOR());
    }

    /*//////////////////////////////////////////////////////////////
                          setFeeRate
    //////////////////////////////////////////////////////////////*/

    // when caller is not the owner → it should revert
    function test_RevertWhen_StrangerSetsFeerate() public {
        vm.expectRevert();
        vm.prank(stranger);
        fm.setFeeRate(10);
    }

    // when newFeeRateBps > MAX_FEE_BPS → it should revert with FeeManager__FeeRateTooHigh
    function test_RevertWhen_FeeRateExceedsMax() public {
        vm.expectRevert(
            abi.encodeWithSelector(FeeManager.FeeManager__FeeRateTooHigh.selector, 101, 100)
        );
        vm.prank(owner);
        fm.setFeeRate(101);
    }

    // when caller is owner and rate is valid → it should update feeRateBps
    function test_SetFeeRate_UpdatesRate() public {
        vm.prank(owner);
        fm.setFeeRate(10);

        assertEq(fm.feeRateBps(), 10);
    }

    // boundary: MAX_FEE_BPS must not revert
    function test_SetFeeRate_AtMax() public {
        vm.prank(owner);
        fm.setFeeRate(100);

        assertEq(fm.feeRateBps(), 100);
    }

    // → it should emit FeeRateUpdated(previousRate, newRate)
    function test_SetFeeRate_EmitsEvent() public {
        vm.expectEmit(false, false, false, true);
        emit FeeManager.FeeRateUpdated(5, 10);

        vm.prank(owner);
        fm.setFeeRate(10);
    }

    /*//////////////////////////////////////////////////////////////
                          setLpShare
    //////////////////////////////////////////////////////////////*/

    // when caller is not the owner → it should revert
    function test_RevertWhen_StrangerSetsLpShare() public {
        vm.expectRevert();
        vm.prank(stranger);
        fm.setLpShare(5_000);
    }

    // when newLpShareBps > BPS_DENOMINATOR → it should revert with FeeManager__InvalidLpShare
    function test_RevertWhen_LpShareExceedsDenominator() public {
        vm.expectRevert(
            abi.encodeWithSelector(FeeManager.FeeManager__InvalidLpShare.selector, 10_001, 10_000)
        );
        vm.prank(owner);
        fm.setLpShare(10_001);
    }

    // when caller is owner and share is valid → it should update lpShareBps and complement
    function test_SetLpShare_UpdatesShareAndComplement() public {
        vm.prank(owner);
        fm.setLpShare(7_500);

        assertEq(fm.lpShareBps(),       7_500);
        assertEq(fm.protocolShareBps(), 2_500);
    }

    // boundary: 10_000 → 100 % to LPs
    function test_SetLpShare_FullToLps() public {
        vm.prank(owner);
        fm.setLpShare(10_000);

        assertEq(fm.lpShareBps(),       10_000);
        assertEq(fm.protocolShareBps(), 0);
    }

    // boundary: 0 → 100 % to protocol
    function test_SetLpShare_FullToProtocol() public {
        vm.prank(owner);
        fm.setLpShare(0);

        assertEq(fm.lpShareBps(),       0);
        assertEq(fm.protocolShareBps(), 10_000);
    }

    // → it should emit LpShareUpdated(previousShare, newShare)
    function test_SetLpShare_EmitsEvent() public {
        vm.expectEmit(false, false, false, true);
        emit FeeManager.LpShareUpdated(8_000, 7_500);

        vm.prank(owner);
        fm.setLpShare(7_500);
    }

    /*//////////////////////////////////////////////////////////////
                          setTreasury
    //////////////////////////////////////////////////////////////*/

    // when caller is not the owner → it should revert
    function test_RevertWhen_StrangerSetsTreasury() public {
        vm.expectRevert();
        vm.prank(stranger);
        fm.setTreasury(newTreas);
    }

    // when newTreasury is address(0) → it should revert with FeeManager__ZeroAddress
    function test_RevertWhen_ZeroTreasuryUpdate() public {
        vm.expectRevert(FeeManager.FeeManager__ZeroAddress.selector);
        vm.prank(owner);
        fm.setTreasury(address(0));
    }

    // when caller is owner and newTreasury is valid → it should update treasury
    function test_SetTreasury_UpdatesTreasury() public {
        vm.prank(owner);
        fm.setTreasury(newTreas);

        assertEq(fm.treasury(), newTreas);
    }

    // → it should emit TreasuryUpdated(previousTreasury, newTreasury)
    function test_SetTreasury_EmitsEvent() public {
        vm.expectEmit(true, true, false, false);
        emit FeeManager.TreasuryUpdated(treasury, newTreas);

        vm.prank(owner);
        fm.setTreasury(newTreas);
    }

    /*//////////////////////////////////////////////////////////////
                        FUZZ / INVARIANTS
    //////////////////////////////////////////////////////////////*/

    // fuzz: lpFee + protocolFee always equals totalFee — no value lost
    function testFuzz_CalculateFee_NoLoss(uint128 amount, uint8 rate, uint16 lpShare) public {
        rate    = uint8(bound(rate,    0, 100));
        lpShare = uint16(bound(lpShare, 0, 10_000));

        vm.startPrank(owner);
        fm.setFeeRate(rate);
        fm.setLpShare(lpShare);
        vm.stopPrank();

        (uint256 lp, uint256 proto) = fm.calculateFee(amount);

        uint256 expectedTotal = (uint256(amount) * rate) / 10_000;
        assertEq(lp + proto, expectedTotal, "fee components must sum to total");
        assertLe(lp,    expectedTotal,      "lpFee must not exceed totalFee");
        assertLe(proto, expectedTotal,      "protocolFee must not exceed totalFee");
    }

    // fuzz: setFeeRate accepts [0, 100] and rejects anything above
    function testFuzz_SetFeeRate_OnlyValidRange(uint256 rate) public {
        if (rate > 100) {
            vm.expectRevert(
                abi.encodeWithSelector(FeeManager.FeeManager__FeeRateTooHigh.selector, rate, 100)
            );
        }
        vm.prank(owner);
        fm.setFeeRate(rate);

        if (rate <= 100) assertEq(fm.feeRateBps(), rate);
    }

    // fuzz: setLpShare accepts [0, 10_000] and rejects anything above
    function testFuzz_SetLpShare_OnlyValidRange(uint256 share) public {
        if (share > 10_000) {
            vm.expectRevert(
                abi.encodeWithSelector(FeeManager.FeeManager__InvalidLpShare.selector, share, 10_000)
            );
        }
        vm.prank(owner);
        fm.setLpShare(share);

        if (share <= 10_000) assertEq(fm.lpShareBps(), share);
    }

    // fuzz: only the owner can call any setter
    function testFuzz_OnlyOwnerCanCallSetters(address caller) public {
        vm.assume(caller != owner);

        vm.startPrank(caller);

        vm.expectRevert();
        fm.setFeeRate(10);

        vm.expectRevert();
        fm.setLpShare(5_000);

        vm.expectRevert();
        fm.setTreasury(newTreas);

        vm.stopPrank();
    }
}
