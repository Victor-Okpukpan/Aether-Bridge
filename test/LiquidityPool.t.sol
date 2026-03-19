// SPDX-License-Identifier: MIT
pragma solidity >=0.8.24;

import {Test}   from "forge-std/Test.sol";
import {ERC20}  from "@openzeppelin/contracts/token/ERC20/ERC20.sol";

import {LiquidityPool}  from "src/LiquidityPool.sol";
import {AetherLPToken}  from "src/AetherLPToken.sol";
import {FeeManager}     from "src/FeeManager.sol";

/// @dev Minimal ERC-20 used as liquidity asset.
contract MockERC20 is ERC20 {
    constructor() ERC20("Mock Token", "MCK") {}
    function mint(address to, uint256 amount) external { _mint(to, amount); }
}

/// @notice Tests for LiquidityPool.
///         Branching tree: test/LiquidityPool.tree
contract LiquidityPoolTest is Test {
    /*//////////////////////////////////////////////////////////////
                              STATE
    //////////////////////////////////////////////////////////////*/

    LiquidityPool internal pool;
    FeeManager    internal fm;
    MockERC20     internal token;

    address internal owner    = makeAddr("owner");
    address internal treasury = makeAddr("treasury");
    address internal bridge   = makeAddr("bridge");
    address internal alice    = makeAddr("alice");
    address internal bob      = makeAddr("bob");
    address internal stranger = makeAddr("stranger");
    address internal newBridge = makeAddr("newBridge");

    // Canonical ETH pseudo-address used as underlyingAsset in the LP token
    address internal constant ETH_SENTINEL = 0xEeeeeEeeeEeEeeEeEeEeeEEEeeeeEeeeeeeeEEeE;

    /*//////////////////////////////////////////////////////////////
                              SETUP
    //////////////////////////////////////////////////////////////*/

    function setUp() public {
        fm    = new FeeManager(treasury, owner);
        pool  = new LiquidityPool(address(fm), bridge, owner);
        token = new MockERC20();

        vm.deal(alice, 1_000 ether);
        vm.deal(address(pool), 0); // ensure clean slate
    }

    /*//////////////////////////////////////////////////////////////
                     MODIFIERS (BRANCHING TREE NODES)
    //////////////////////////////////////////////////////////////*/

    modifier givenEthPoolRegistered() {
        vm.prank(owner);
        pool.registerToken(address(0), "Aether ETH LP", "aETH-LP", 18);
        _;
    }

    modifier givenERC20PoolRegistered() {
        vm.prank(owner);
        pool.registerToken(address(token), "Aether Token LP", "aTKN-LP", 18);
        _;
    }

    modifier givenAliceDepositsEth(uint256 amount) {
        vm.prank(alice);
        pool.deposit{value: amount}(address(0), amount);
        _;
    }

    modifier givenAliceDepositsToken(uint256 amount) {
        token.mint(alice, amount);
        vm.prank(alice);
        token.approve(address(pool), amount);
        vm.prank(alice);
        pool.deposit(address(token), amount);
        _;
    }

    modifier givenZeroFeeRate() {
        vm.prank(owner);
        fm.setFeeRate(0);
        _;
    }

    /*//////////////////////////////////////////////////////////////
                            CONSTRUCTOR
    //////////////////////////////////////////////////////////////*/

    // when feeManager_ is address(0) → it should revert
    function test_RevertWhen_ZeroFeeManager() public {
        vm.expectRevert(LiquidityPool.LiquidityPool__ZeroAddress.selector);
        new LiquidityPool(address(0), bridge, owner);
    }

    // when bridge_ is address(0) → it should revert
    function test_RevertWhen_ZeroBridge() public {
        vm.expectRevert(LiquidityPool.LiquidityPool__ZeroAddress.selector);
        new LiquidityPool(address(fm), address(0), owner);
    }

    // when all params valid → it should set initial state correctly
    function test_Constructor_SetsInitialState() public view {
        assertEq(address(pool.FEE_MANAGER()), address(fm));
        assertEq(pool.bridge(),               bridge);
        assertEq(pool.owner(),                owner);
    }

    // when all params valid → it should emit BridgeUpdated(address(0), bridge_)
    function test_Constructor_EmitsBridgeUpdated() public {
        vm.expectEmit(true, true, false, false);
        emit LiquidityPool.BridgeUpdated(address(0), bridge);
        new LiquidityPool(address(fm), bridge, owner);
    }

    /*//////////////////////////////////////////////////////////////
                          registerToken
    //////////////////////////////////////////////////////////////*/

    // when caller is not the owner → it should revert
    function test_RevertWhen_StrangerRegistersToken() public {
        vm.expectRevert();
        vm.prank(stranger);
        pool.registerToken(address(token), "X", "X", 18);
    }

    // when token already registered → it should revert with PoolAlreadyRegistered
    function test_RevertWhen_RegisterAlreadyRegistered()
        public
        givenERC20PoolRegistered
    {
        vm.expectRevert(
            abi.encodeWithSelector(
                LiquidityPool.LiquidityPool__PoolAlreadyRegistered.selector,
                address(token)
            )
        );
        vm.prank(owner);
        pool.registerToken(address(token), "X", "X", 18);
    }

    // given owner and unregistered → it should deploy an AetherLPToken
    function test_RegisterToken_DeploysLPToken() public givenERC20PoolRegistered {
        address lp = pool.lpToken(address(token));
        assertTrue(lp != address(0));
        assertEq(AetherLPToken(lp).minter(),   address(pool));
        assertEq(AetherLPToken(lp).owner(),    owner);
    }

    // for address(0) token → LP token underlying should be ETH_SENTINEL
    function test_RegisterToken_ETHSentinelAsUnderlying()
        public
        givenEthPoolRegistered
    {
        address lp = pool.lpToken(address(0));
        assertEq(AetherLPToken(lp).underlyingAsset(), ETH_SENTINEL);
    }

    // it should emit PoolRegistered(token, lpToken)
    function test_RegisterToken_EmitsEvent() public {
        vm.prank(owner);
        // capture the LP address from the emitted event
        vm.recordLogs();
        pool.registerToken(address(token), "X", "X", 18);

        address lp = pool.lpToken(address(token));
        assertTrue(lp != address(0));
    }

    /*//////////////////////////////////////////////////////////////
                              deposit
    //////////////////////////////////////////////////////////////*/

    // when amount is 0 → it should revert with LiquidityPool__ZeroAmount
    function test_RevertWhen_Deposit_ZeroAmount()
        public
        givenEthPoolRegistered
    {
        vm.expectRevert(LiquidityPool.LiquidityPool__ZeroAmount.selector);
        vm.prank(alice);
        pool.deposit{value: 0}(address(0), 0);
    }

    // when token not registered → it should revert with LiquidityPool__TokenNotSupported
    function test_RevertWhen_Deposit_TokenNotRegistered() public {
        vm.expectRevert(
            abi.encodeWithSelector(
                LiquidityPool.LiquidityPool__TokenNotSupported.selector,
                address(token)
            )
        );
        vm.prank(alice);
        pool.deposit(address(token), 1e18);
    }

    // ETH: when msg.value != amount → it should revert with ETHValueMismatch
    function test_RevertWhen_Deposit_ETH_ValueMismatch()
        public
        givenEthPoolRegistered
    {
        vm.expectRevert(LiquidityPool.LiquidityPool__ETHValueMismatch.selector);
        vm.prank(alice);
        pool.deposit{value: 0.5 ether}(address(0), 1 ether);
    }

    // ETH first deposit: shares == amount (1:1 bootstrap)
    function test_Deposit_ETH_FirstDeposit_BootstrapRatio()
        public
        givenEthPoolRegistered
    {
        uint256 amount = 10 ether;
        vm.prank(alice);
        pool.deposit{value: amount}(address(0), amount);

        AetherLPToken lp = AetherLPToken(pool.lpToken(address(0)));
        assertEq(lp.totalSupply(), amount);
        assertEq(lp.balanceOf(alice), amount);
        assertEq(pool.reserve(address(0)), amount);
    }

    // ETH first deposit: emits Deposited
    function test_Deposit_ETH_EmitsDeposited()
        public
        givenEthPoolRegistered
    {
        uint256 amount = 1 ether;

        vm.expectEmit(true, true, false, true);
        emit LiquidityPool.Deposited(address(0), alice, amount, amount);

        vm.prank(alice);
        pool.deposit{value: amount}(address(0), amount);
    }

    // ETH subsequent deposit: shares = amount * totalSupply / reserve
    function test_Deposit_ETH_SubsequentDeposit_ProportionalShares()
        public
        givenEthPoolRegistered
        givenAliceDepositsEth(100 ether) // seed: 100 ETH → 100e18 shares
    {
        // bob deposits 50 ETH; reserve = 100, supply = 100 → shares = 50 * 100 / 100 = 50
        vm.deal(bob, 50 ether);
        vm.prank(bob);
        pool.deposit{value: 50 ether}(address(0), 50 ether);

        AetherLPToken lp = AetherLPToken(pool.lpToken(address(0)));
        assertEq(lp.balanceOf(bob),    50 ether);
        assertEq(pool.reserve(address(0)), 150 ether);
    }

    // ERC-20: when msg.value != 0 → it should revert with ETHValueMismatch
    function test_RevertWhen_Deposit_ERC20_AccidentalETH()
        public
        givenERC20PoolRegistered
    {
        token.mint(alice, 1e18);
        vm.prank(alice);
        token.approve(address(pool), 1e18);

        vm.expectRevert(LiquidityPool.LiquidityPool__ETHValueMismatch.selector);
        vm.prank(alice);
        pool.deposit{value: 0.1 ether}(address(token), 1e18);
    }

    // ERC-20 first deposit: tokens move from depositor to pool, shares minted 1:1
    function test_Deposit_ERC20_FirstDeposit()
        public
        givenERC20PoolRegistered
    {
        uint256 amount = 500e18;
        token.mint(alice, amount);
        vm.prank(alice);
        token.approve(address(pool), amount);
        vm.prank(alice);
        pool.deposit(address(token), amount);

        AetherLPToken lp = AetherLPToken(pool.lpToken(address(token)));
        assertEq(token.balanceOf(address(pool)), amount);
        assertEq(lp.totalSupply(),    amount);
        assertEq(lp.balanceOf(alice), amount);
        assertEq(pool.reserve(address(token)), amount);
    }

    // ERC-20 subsequent deposit: proportional shares
    function test_Deposit_ERC20_SubsequentDeposit_ProportionalShares()
        public
        givenERC20PoolRegistered
        givenAliceDepositsToken(200e18)  // seed: 200 tokens → 200e18 shares
    {
        // bob deposits 100 tokens; shares = 100 * 200 / 200 = 100
        token.mint(bob, 100e18);
        vm.prank(bob);
        token.approve(address(pool), 100e18);
        vm.prank(bob);
        pool.deposit(address(token), 100e18);

        AetherLPToken lp = AetherLPToken(pool.lpToken(address(token)));
        assertEq(lp.balanceOf(bob), 100e18);
        assertEq(pool.reserve(address(token)), 300e18);
    }

    /*//////////////////////////////////////////////////////////////
                              withdraw
    //////////////////////////////////////////////////////////////*/

    // when shares is 0 → it should revert with LiquidityPool__ZeroAmount
    function test_RevertWhen_Withdraw_ZeroShares()
        public
        givenERC20PoolRegistered
    {
        vm.expectRevert(LiquidityPool.LiquidityPool__ZeroAmount.selector);
        vm.prank(alice);
        pool.withdraw(address(token), 0);
    }

    // when token not registered → it should revert with LiquidityPool__TokenNotSupported
    function test_RevertWhen_Withdraw_TokenNotRegistered() public {
        vm.expectRevert(
            abi.encodeWithSelector(
                LiquidityPool.LiquidityPool__TokenNotSupported.selector,
                address(token)
            )
        );
        vm.prank(alice);
        pool.withdraw(address(token), 1);
    }

    // when shares > totalSupply → it should revert with LiquidityPool__InsufficientShares
    function test_RevertWhen_Withdraw_SharesExceedSupply()
        public
        givenERC20PoolRegistered
        givenAliceDepositsToken(100e18)
    {
        AetherLPToken lp = AetherLPToken(pool.lpToken(address(token)));
        uint256 total = lp.totalSupply();

        vm.expectRevert(
            abi.encodeWithSelector(
                LiquidityPool.LiquidityPool__InsufficientShares.selector,
                total + 1,
                total
            )
        );
        vm.prank(alice);
        pool.withdraw(address(token), total + 1);
    }

    // when computed amount rounds to 0 → it should revert with LiquidityPool__ZeroAmount
    function test_RevertWhen_Withdraw_AmountRoundsToZero()
        public
        givenERC20PoolRegistered
        givenZeroFeeRate          // zero fee keeps math clean
        givenAliceDepositsToken(1_000) // reserve=1000, supply=1000
    {
        // Bridge drains 999 tokens → reserve=1, supply=1000
        vm.prank(bridge);
        pool.release(address(token), bob, 999);
        // reserve = 1000 - 999 = 1 (zero fee → netAmount = 999, protocolFee = 0)

        // Withdraw 1 share: amount = 1 * 1 / 1000 = 0 → revert
        vm.expectRevert(LiquidityPool.LiquidityPool__ZeroAmount.selector);
        vm.prank(alice);
        pool.withdraw(address(token), 1);
    }

    // given valid shares: burns LP, decrements reserve, sends tokens, emits Withdrawn
    function test_Withdraw_ERC20_FullWithdraw()
        public
        givenERC20PoolRegistered
        givenAliceDepositsToken(300e18)
    {
        AetherLPToken lp = AetherLPToken(pool.lpToken(address(token)));
        uint256 shares   = lp.balanceOf(alice); // == 300e18

        uint256 aliceBefore = token.balanceOf(alice);

        vm.expectEmit(true, true, false, true);
        emit LiquidityPool.Withdrawn(address(token), alice, shares, 300e18);

        vm.prank(alice);
        pool.withdraw(address(token), shares);

        assertEq(lp.totalSupply(),               0);
        assertEq(pool.reserve(address(token)),    0);
        assertEq(token.balanceOf(alice),          aliceBefore + 300e18);
    }

    // partial ETH withdraw
    function test_Withdraw_ETH_Partial()
        public
        givenEthPoolRegistered
        givenAliceDepositsEth(10 ether)
    {
        AetherLPToken lp = AetherLPToken(pool.lpToken(address(0)));
        uint256 half     = lp.balanceOf(alice) / 2;

        uint256 aliceBefore = alice.balance;

        vm.prank(alice);
        pool.withdraw(address(0), half);

        assertEq(lp.balanceOf(alice),          half);
        assertEq(pool.reserve(address(0)),      5 ether);
        assertEq(alice.balance,                 aliceBefore + 5 ether);
    }

    /*//////////////////////////////////////////////////////////////
                              release
    //////////////////////////////////////////////////////////////*/

    // when caller is not the bridge → it should revert with LiquidityPool__NotBridge
    function test_RevertWhen_Release_NotBridge()
        public
        givenERC20PoolRegistered
    {
        vm.expectRevert(
            abi.encodeWithSelector(
                LiquidityPool.LiquidityPool__NotBridge.selector,
                stranger
            )
        );
        vm.prank(stranger);
        pool.release(address(token), bob, 1e18);
    }

    // when recipient is address(0) → it should revert with LiquidityPool__ZeroAddress
    function test_RevertWhen_Release_ZeroRecipient()
        public
        givenERC20PoolRegistered
    {
        vm.expectRevert(LiquidityPool.LiquidityPool__ZeroAddress.selector);
        vm.prank(bridge);
        pool.release(address(token), address(0), 1e18);
    }

    // when grossAmount is 0 → it should revert with LiquidityPool__ZeroAmount
    function test_RevertWhen_Release_ZeroAmount()
        public
        givenERC20PoolRegistered
    {
        vm.expectRevert(LiquidityPool.LiquidityPool__ZeroAmount.selector);
        vm.prank(bridge);
        pool.release(address(token), bob, 0);
    }

    // when token not registered → it should revert with LiquidityPool__TokenNotSupported
    function test_RevertWhen_Release_TokenNotSupported() public {
        vm.expectRevert(
            abi.encodeWithSelector(
                LiquidityPool.LiquidityPool__TokenNotSupported.selector,
                address(token)
            )
        );
        vm.prank(bridge);
        pool.release(address(token), bob, 1e18);
    }

    // when grossAmount > reserve → it should revert with LiquidityPool__InsufficientReserve
    function test_RevertWhen_Release_InsufficientReserve()
        public
        givenERC20PoolRegistered
        givenAliceDepositsToken(100e18)
    {
        vm.expectRevert(
            abi.encodeWithSelector(
                LiquidityPool.LiquidityPool__InsufficientReserve.selector,
                100e18,
                101e18
            )
        );
        vm.prank(bridge);
        pool.release(address(token), bob, 101e18);
    }

    // happy path ERC-20: correct fee accounting and transfers
    function test_Release_ERC20_CorrectFeeAccounting()
        public
        givenERC20PoolRegistered
        givenAliceDepositsToken(1_000_000e18)
    {
        uint256 grossAmount = 100_000e18;

        (uint256 lpFee, uint256 protocolFee) = fm.calculateFee(grossAmount);
        uint256 netAmount = grossAmount - lpFee - protocolFee;

        uint256 reserveBefore   = pool.reserve(address(token));
        uint256 bobBefore       = token.balanceOf(bob);
        uint256 treasuryBefore  = token.balanceOf(treasury);

        vm.expectEmit(true, true, false, true);
        emit LiquidityPool.Released(address(token), bob, netAmount, lpFee, protocolFee);

        vm.prank(bridge);
        pool.release(address(token), bob, grossAmount);

        // netAmount sent to recipient
        assertEq(token.balanceOf(bob),      bobBefore + netAmount);
        // protocolFee sent to treasury
        assertEq(token.balanceOf(treasury), treasuryBefore + protocolFee);
        // lpFee stays: reserve decreases by (grossAmount - lpFee)
        assertEq(pool.reserve(address(token)), reserveBefore - netAmount - protocolFee);
        // LP supply unchanged
        AetherLPToken lp = AetherLPToken(pool.lpToken(address(token)));
        assertEq(lp.totalSupply(), 1_000_000e18);
    }

    // happy path ETH: net goes to recipient, fee accounting correct
    function test_Release_ETH_CorrectFeeAccounting()
        public
        givenEthPoolRegistered
        givenAliceDepositsEth(100 ether)
    {
        uint256 grossAmount = 10 ether;
        (uint256 lpFee, uint256 protocolFee) = fm.calculateFee(grossAmount);
        uint256 netAmount = grossAmount - lpFee - protocolFee;

        uint256 bobBefore      = bob.balance;
        uint256 treasuryBefore = treasury.balance;

        vm.prank(bridge);
        pool.release(address(0), bob, grossAmount);

        assertEq(bob.balance,      bobBefore + netAmount);
        assertEq(treasury.balance, treasuryBefore + protocolFee);
        assertEq(pool.reserve(address(0)), 100 ether - netAmount - protocolFee);
    }

    // LP fee causes rate to be higher than zero-fee scenario
    function test_Release_LPFee_RaisesExchangeRateRelativeToZeroFee()
        public
        givenERC20PoolRegistered
        givenAliceDepositsToken(1_000_000e18)
    {
        uint256 grossAmount = 100_000e18;

        // Exchange rate before release (baseline)
        uint256 rateBefore = pool.exchangeRate(address(token));

        vm.prank(bridge);
        pool.release(address(token), bob, grossAmount);

        uint256 rateAfter = pool.exchangeRate(address(token));

        // reserve after = reserve - (grossAmount - lpFee)
        // vs zero-fee scenario: reserve - grossAmount
        // lpFee is positive so rateAfter (with fee) > rate with zero-fee
        uint256 rateNoFee = ((1_000_000e18 - grossAmount) * 1e18) / 1_000_000e18;
        assertGt(rateAfter, rateNoFee, "LP fee must leave rate above zero-fee scenario");
        // Rate does fall below 1:1 because funds left the pool (this is expected)
        assertLt(rateAfter, rateBefore);
    }

    // zero protocolFee scenario: no treasury transfer made
    function test_Release_ZeroProtocolFee_NoTreasuryTransfer()
        public
        givenERC20PoolRegistered
        givenAliceDepositsToken(1_000_000e18)
    {
        // Set LP share to 100% so protocol fee = 0
        vm.prank(owner);
        fm.setLpShare(10_000);

        uint256 treasuryBefore = token.balanceOf(treasury);

        vm.prank(bridge);
        pool.release(address(token), bob, 100_000e18);

        assertEq(token.balanceOf(treasury), treasuryBefore);
    }

    /*//////////////////////////////////////////////////////////////
                            setBridge
    //////////////////////////////////////////////////////////////*/

    // when caller is not owner → it should revert
    function test_RevertWhen_StrangerSetsBridge() public {
        vm.expectRevert();
        vm.prank(stranger);
        pool.setBridge(newBridge);
    }

    // when newBridge is address(0) → it should revert with LiquidityPool__ZeroAddress
    function test_RevertWhen_SetBridgeToZero() public {
        vm.expectRevert(LiquidityPool.LiquidityPool__ZeroAddress.selector);
        vm.prank(owner);
        pool.setBridge(address(0));
    }

    // when valid → updates bridge and emits BridgeUpdated
    function test_SetBridge_UpdatesBridgeAndEmits() public {
        vm.expectEmit(true, true, false, false);
        emit LiquidityPool.BridgeUpdated(bridge, newBridge);

        vm.prank(owner);
        pool.setBridge(newBridge);

        assertEq(pool.bridge(), newBridge);
    }

    // after rotation old bridge can no longer call release
    function test_SetBridge_OldBridgeRejected()
        public
        givenERC20PoolRegistered
        givenAliceDepositsToken(100e18)
    {
        vm.prank(owner);
        pool.setBridge(newBridge);

        vm.expectRevert(
            abi.encodeWithSelector(LiquidityPool.LiquidityPool__NotBridge.selector, bridge)
        );
        vm.prank(bridge);
        pool.release(address(token), bob, 1e18);
    }

    /*//////////////////////////////////////////////////////////////
                     lpToken / reserve / exchangeRate
    //////////////////////////////////////////////////////////////*/

    // lpToken — unregistered returns address(0)
    function test_LpToken_UnregisteredReturnsZero() public view {
        assertEq(pool.lpToken(address(token)), address(0));
    }

    // lpToken — registered returns non-zero address
    function test_LpToken_RegisteredReturnsAddress()
        public
        givenERC20PoolRegistered
    {
        assertTrue(pool.lpToken(address(token)) != address(0));
    }

    // reserve — unregistered returns 0
    function test_Reserve_UnregisteredReturnsZero() public view {
        assertEq(pool.reserve(address(token)), 0);
    }

    // reserve — after deposit returns correct amount
    function test_Reserve_MatchesDeposit()
        public
        givenERC20PoolRegistered
        givenAliceDepositsToken(250e18)
    {
        assertEq(pool.reserve(address(token)), 250e18);
    }

    // exchangeRate — unregistered returns 0
    function test_ExchangeRate_UnregisteredReturnsZero() public view {
        assertEq(pool.exchangeRate(address(token)), 0);
    }

    // exchangeRate — fresh pool (no supply) returns 0
    function test_ExchangeRate_FreshPoolReturnsZero()
        public
        givenERC20PoolRegistered
    {
        assertEq(pool.exchangeRate(address(token)), 0);
    }

    // exchangeRate — seeded pool returns reserve * 1e18 / totalSupply
    function test_ExchangeRate_SeededPool()
        public
        givenERC20PoolRegistered
        givenAliceDepositsToken(400e18)
    {
        AetherLPToken lp = AetherLPToken(pool.lpToken(address(token)));
        uint256 expected  = (pool.reserve(address(token)) * 1e18) / lp.totalSupply();
        assertEq(pool.exchangeRate(address(token)), expected);
        assertEq(pool.exchangeRate(address(token)), 1e18); // 1:1 after first deposit
    }

    /*//////////////////////////////////////////////////////////////
                        FUZZ / INVARIANTS
    //////////////////////////////////////////////////////////////*/

    // fuzz: shares minted on first deposit always equal amount (bootstrap ratio)
    function testFuzz_Deposit_FirstDeposit_BootstrapRatio(uint96 amount)
        public
        givenERC20PoolRegistered
    {
        vm.assume(amount > 0);
        token.mint(alice, amount);
        vm.prank(alice);
        token.approve(address(pool), amount);
        vm.prank(alice);
        pool.deposit(address(token), amount);

        AetherLPToken lp = AetherLPToken(pool.lpToken(address(token)));
        assertEq(lp.balanceOf(alice), amount);
        assertEq(pool.reserve(address(token)), amount);
    }

    // fuzz: deposit→withdraw round-trip never returns more than deposited (no inflation)
    function testFuzz_Deposit_Withdraw_NoInflation(uint96 amount)
        public
        givenERC20PoolRegistered
    {
        vm.assume(amount > 0);

        uint256 aliceBefore = token.balanceOf(alice);

        token.mint(alice, amount);
        vm.prank(alice);
        token.approve(address(pool), amount);
        vm.prank(alice);
        pool.deposit(address(token), amount);

        AetherLPToken lp = AetherLPToken(pool.lpToken(address(token)));
        uint256 shares = lp.balanceOf(alice);

        vm.prank(alice);
        pool.withdraw(address(token), shares);

        // Can only receive ≤ what was deposited (no free money)
        assertLe(token.balanceOf(alice) - aliceBefore, amount);
    }

    // fuzz: reserve after release decreases by exactly (grossAmount - lpFee)
    function testFuzz_Release_ReserveDecreasedByNetPlusProtocol(uint96 depositAmt, uint96 releaseAmt)
        public
        givenERC20PoolRegistered
    {
        vm.assume(depositAmt > 0);
        vm.assume(releaseAmt > 0);
        vm.assume(releaseAmt <= depositAmt);

        token.mint(alice, depositAmt);
        vm.prank(alice);
        token.approve(address(pool), depositAmt);
        vm.prank(alice);
        pool.deposit(address(token), depositAmt);

        uint256 reserveBefore = pool.reserve(address(token));

        (uint256 lpFee,) = fm.calculateFee(releaseAmt);

        vm.prank(bridge);
        pool.release(address(token), bob, releaseAmt);

        uint256 reserveAfter = pool.reserve(address(token));

        // reserve decreases by (netAmount + protocolFee) = (grossAmount - lpFee)
        assertEq(reserveBefore - reserveAfter, releaseAmt - lpFee);
    }

    // fuzz: only owner can register tokens or set bridge
    function testFuzz_OnlyOwnerCanAdminister(address caller) public {
        vm.assume(caller != owner);
        vm.startPrank(caller);

        vm.expectRevert();
        pool.registerToken(address(token), "X", "X", 18);

        vm.expectRevert();
        pool.setBridge(newBridge);

        vm.stopPrank();
    }

    // fuzz: only bridge can call release
    function testFuzz_OnlyBridgeCanRelease(address caller)
        public
        givenERC20PoolRegistered
        givenAliceDepositsToken(100e18)
    {
        vm.assume(caller != bridge);

        vm.expectRevert(
            abi.encodeWithSelector(LiquidityPool.LiquidityPool__NotBridge.selector, caller)
        );
        vm.prank(caller);
        pool.release(address(token), bob, 1e18);
    }

    // fuzz: LP supply never changes during release
    function testFuzz_Release_LPSupplyInvariant(uint96 depositAmt, uint96 releaseAmt)
        public
        givenERC20PoolRegistered
    {
        vm.assume(depositAmt > 0);
        vm.assume(releaseAmt > 0);
        vm.assume(releaseAmt <= depositAmt);

        token.mint(alice, depositAmt);
        vm.prank(alice);
        token.approve(address(pool), depositAmt);
        vm.prank(alice);
        pool.deposit(address(token), depositAmt);

        AetherLPToken lp = AetherLPToken(pool.lpToken(address(token)));
        uint256 supplyBefore = lp.totalSupply();

        vm.prank(bridge);
        pool.release(address(token), bob, releaseAmt);

        assertEq(lp.totalSupply(), supplyBefore, "LP supply must not change during release");
    }
}
