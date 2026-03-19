// SPDX-License-Identifier: MIT
pragma solidity >=0.8.24;

import {Test}    from "forge-std/Test.sol";
import {ERC20}   from "@openzeppelin/contracts/token/ERC20/ERC20.sol";

import {SourceBridge, DepositInitiated, FundsRecovered} from "src/SourceBridge.sol";
import {TokenRegistry} from "src/TokenRegistry.sol";
import {FeeManager}                                        from "src/FeeManager.sol";

/// @dev Minimal ERC-20 used as test fixture.
contract MockERC20 is ERC20 {
    constructor() ERC20("Mock", "MCK") {}
    function mint(address to, uint256 amount) external { _mint(to, amount); }
}

/// @notice Tests for SourceBridge.
///         Branching tree: test/SourceBridge.tree
contract SourceBridgeTest is Test {
    /*//////////////////////////////////////////////////////////////
                              STATE
    //////////////////////////////////////////////////////////////*/

    SourceBridge  internal bridge;
    TokenRegistry internal registry;
    FeeManager    internal feeManager;
    MockERC20     internal token;

    address internal owner    = makeAddr("owner");
    address internal treasury = makeAddr("treasury");
    address internal alice    = makeAddr("alice");
    address internal bob      = makeAddr("bob");
    address internal stranger = makeAddr("stranger");

    // destination-chain equivalent addresses (irrelevant for these tests)
    address internal destToken = makeAddr("destToken");

    /*//////////////////////////////////////////////////////////////
                              SETUP
    //////////////////////////////////////////////////////////////*/

    function setUp() public {
        registry   = new TokenRegistry(owner);
        feeManager = new FeeManager(treasury, owner);
        bridge     = new SourceBridge(address(registry), address(feeManager), owner);
        token      = new MockERC20();

        // Fund alice with ETH and ERC-20
        vm.deal(alice, 100 ether);
        token.mint(alice, 1_000_000e18);
    }

    /*//////////////////////////////////////////////////////////////
                     MODIFIERS (BRANCHING TREE NODES)
    //////////////////////////////////////////////////////////////*/

    modifier givenEthIsRegistered() {
        vm.prank(owner);
        registry.registerToken(address(0), destToken);
        _;
    }

    modifier givenTokenIsRegistered() {
        vm.prank(owner);
        registry.registerToken(address(token), destToken);
        _;
    }

    modifier givenBridgeIsPaused() {
        vm.prank(owner);
        bridge.pause();
        _;
    }

    modifier givenAliceApproved(uint256 amount) {
        vm.prank(alice);
        token.approve(address(bridge), amount);
        _;
    }

    /*//////////////////////////////////////////////////////////////
                           CONSTRUCTOR
    //////////////////////////////////////////////////////////////*/

    // when tokenRegistry_ is address(0) → it should revert
    function test_RevertWhen_ZeroTokenRegistry() public {
        vm.expectRevert(SourceBridge.SourceBridge__ZeroAddress.selector);
        new SourceBridge(address(0), address(feeManager), owner);
    }

    // when feeManager_ is address(0) → it should revert
    function test_RevertWhen_ZeroFeeManager() public {
        vm.expectRevert(SourceBridge.SourceBridge__ZeroAddress.selector);
        new SourceBridge(address(registry), address(0), owner);
    }

    // when all params valid → it should set initial state
    function test_Constructor_SetsInitialState() public view {
        assertEq(address(bridge.TOKEN_REGISTRY()), address(registry));
        assertEq(address(bridge.FEE_MANAGER()),    address(feeManager));
        assertEq(bridge.owner(),                   owner);
        assertEq(bridge.nonce(),                   0);
        assertFalse(bridge.paused());
    }

    /*//////////////////////////////////////////////////////////////
                           depositETH
    //////////////////////////////////////////////////////////////*/

    // when paused → it should revert
    function test_RevertWhen_DepositETH_WhenPaused()
        public
        givenBridgeIsPaused
    {
        vm.expectRevert();
        vm.prank(alice);
        bridge.depositETH{value: 1 ether}(bob);
    }

    // when recipient is address(0) → it should revert
    function test_RevertWhen_DepositETH_ZeroRecipient()
        public
        givenEthIsRegistered
    {
        vm.expectRevert(SourceBridge.SourceBridge__ZeroAddress.selector);
        vm.prank(alice);
        bridge.depositETH{value: 1 ether}(address(0));
    }

    // when msg.value == 0 → it should revert
    function test_RevertWhen_DepositETH_ZeroValue()
        public
        givenEthIsRegistered
    {
        vm.expectRevert(SourceBridge.SourceBridge__ZeroAmount.selector);
        vm.prank(alice);
        bridge.depositETH{value: 0}(bob);
    }

    // when ETH is not registered → it should revert
    function test_RevertWhen_DepositETH_NotRegistered() public {
        vm.expectRevert(
            abi.encodeWithSelector(SourceBridge.SourceBridge__TokenNotSupported.selector, address(0))
        );
        vm.prank(alice);
        bridge.depositETH{value: 1 ether}(bob);
    }

    // happy path — nonce increments
    function test_DepositETH_IncrementsNonce()
        public
        givenEthIsRegistered
    {
        vm.prank(alice);
        bridge.depositETH{value: 1 ether}(bob);

        assertEq(bridge.nonce(), 1);
    }

    // happy path — ETH is locked in contract
    function test_DepositETH_LocksETH()
        public
        givenEthIsRegistered
    {
        vm.prank(alice);
        bridge.depositETH{value: 2 ether}(bob);

        assertEq(address(bridge).balance, 2 ether);
    }

    // happy path — correct event emitted
    function test_DepositETH_EmitsEvent()
        public
        givenEthIsRegistered
    {
        uint256 amount = 1 ether;
        (uint256 lpFee, uint256 protocolFee) = feeManager.calculateFee(amount);

        vm.expectEmit(true, true, true, true);
        emit DepositInitiated(address(0), bob, 1, amount, lpFee + protocolFee, alice);

        vm.prank(alice);
        bridge.depositETH{value: amount}(bob);
    }

    /*//////////////////////////////////////////////////////////////
                          depositToken
    //////////////////////////////////////////////////////////////*/

    // when paused → it should revert
    function test_RevertWhen_DepositToken_WhenPaused()
        public
        givenBridgeIsPaused
        givenTokenIsRegistered
    {
        vm.expectRevert();
        vm.prank(alice);
        bridge.depositToken(address(token), bob, 100e18);
    }

    // when token is address(0) → it should revert
    function test_RevertWhen_DepositToken_ZeroToken()
        public
        givenTokenIsRegistered
    {
        vm.expectRevert(SourceBridge.SourceBridge__ZeroAddress.selector);
        vm.prank(alice);
        bridge.depositToken(address(0), bob, 100e18);
    }

    // when recipient is address(0) → it should revert
    function test_RevertWhen_DepositToken_ZeroRecipient()
        public
        givenTokenIsRegistered
    {
        vm.expectRevert(SourceBridge.SourceBridge__ZeroAddress.selector);
        vm.prank(alice);
        bridge.depositToken(address(token), address(0), 100e18);
    }

    // when amount is 0 → it should revert
    function test_RevertWhen_DepositToken_ZeroAmount()
        public
        givenTokenIsRegistered
    {
        vm.expectRevert(SourceBridge.SourceBridge__ZeroAmount.selector);
        vm.prank(alice);
        bridge.depositToken(address(token), bob, 0);
    }

    // when token is not registered → it should revert
    function test_RevertWhen_DepositToken_NotRegistered() public {
        vm.expectRevert(
            abi.encodeWithSelector(SourceBridge.SourceBridge__TokenNotSupported.selector, address(token))
        );
        vm.prank(alice);
        bridge.depositToken(address(token), bob, 100e18);
    }

    // happy path — nonce increments
    function test_DepositToken_IncrementsNonce()
        public
        givenTokenIsRegistered
        givenAliceApproved(100e18)
    {
        vm.prank(alice);
        bridge.depositToken(address(token), bob, 100e18);

        assertEq(bridge.nonce(), 1);
    }

    // happy path — tokens are held by bridge
    function test_DepositToken_LocksTokens()
        public
        givenTokenIsRegistered
        givenAliceApproved(500e18)
    {
        vm.prank(alice);
        bridge.depositToken(address(token), bob, 500e18);

        assertEq(token.balanceOf(address(bridge)), 500e18);
        assertEq(token.balanceOf(alice), 1_000_000e18 - 500e18);
    }

    // happy path — correct event emitted
    function test_DepositToken_EmitsEvent()
        public
        givenTokenIsRegistered
        givenAliceApproved(200e18)
    {
        uint256 amount = 200e18;
        (uint256 lpFee, uint256 protocolFee) = feeManager.calculateFee(amount);

        vm.expectEmit(true, true, true, true);
        emit DepositInitiated(address(token), bob, 1, amount, lpFee + protocolFee, alice);

        vm.prank(alice);
        bridge.depositToken(address(token), bob, amount);
    }

    /*//////////////////////////////////////////////////////////////
                         pause / unpause
    //////////////////////////////////////////////////////////////*/

    // stranger cannot pause
    function test_RevertWhen_StrangerPauses() public {
        vm.expectRevert();
        vm.prank(stranger);
        bridge.pause();
    }

    // stranger cannot unpause
    function test_RevertWhen_StrangerUnpauses()
        public
        givenBridgeIsPaused
    {
        vm.expectRevert();
        vm.prank(stranger);
        bridge.unpause();
    }

    // owner can pause and it should emit Paused
    function test_Pause_EmitsEvent() public {
        vm.expectEmit(true, false, false, false);
        emit Pausable.Paused(owner);

        vm.prank(owner);
        bridge.pause();

        assertTrue(bridge.paused());
    }

    // owner can unpause and deposits are re-enabled
    function test_Unpause_ReEnablesDeposits()
        public
        givenBridgeIsPaused
        givenEthIsRegistered
    {
        vm.prank(owner);
        bridge.unpause();

        assertFalse(bridge.paused());

        // Deposit should now succeed
        vm.prank(alice);
        bridge.depositETH{value: 1 ether}(bob);
        assertEq(bridge.nonce(), 1);
    }

    /*//////////////////////////////////////////////////////////////
                          recoverFunds
    //////////////////////////////////////////////////////////////*/

    // stranger cannot recover
    function test_RevertWhen_StrangerRecovers() public {
        vm.expectRevert();
        vm.prank(stranger);
        bridge.recoverFunds(address(0), stranger, 1 ether);
    }

    // to == address(0) → revert
    function test_RevertWhen_RecoverToZero() public {
        vm.expectRevert(SourceBridge.SourceBridge__ZeroAddress.selector);
        vm.prank(owner);
        bridge.recoverFunds(address(0), address(0), 1 ether);
    }

    // amount == 0 → revert
    function test_RevertWhen_RecoverZeroAmount() public {
        vm.expectRevert(SourceBridge.SourceBridge__ZeroAmount.selector);
        vm.prank(owner);
        bridge.recoverFunds(address(0), owner, 0);
    }

    // recover ETH — sends ETH to `to`
    function test_RecoverFunds_ETH()
        public
        givenEthIsRegistered
    {
        // Seed the bridge with ETH via a normal deposit
        vm.prank(alice);
        bridge.depositETH{value: 5 ether}(bob);

        uint256 beforeBal = owner.balance;

        vm.expectEmit(true, true, false, true);
        emit FundsRecovered(address(0), owner, 5 ether);

        vm.prank(owner);
        bridge.recoverFunds(address(0), owner, 5 ether);

        assertEq(address(bridge).balance, 0);
        assertEq(owner.balance, beforeBal + 5 ether);
    }

    // recover ERC-20 — sends tokens to `to`
    function test_RecoverFunds_ERC20()
        public
        givenTokenIsRegistered
        givenAliceApproved(1_000e18)
    {
        vm.prank(alice);
        bridge.depositToken(address(token), bob, 1_000e18);

        vm.expectEmit(true, true, false, true);
        emit FundsRecovered(address(token), owner, 1_000e18);

        vm.prank(owner);
        bridge.recoverFunds(address(token), owner, 1_000e18);

        assertEq(token.balanceOf(address(bridge)), 0);
        assertEq(token.balanceOf(owner), 1_000e18);
    }

    /*//////////////////////////////////////////////////////////////
                         NONCE ORDERING
    //////////////////////////////////////////////////////////////*/

    // sequential deposits produce strictly increasing nonces
    function test_Nonce_StrictlyIncreasing()
        public
        givenEthIsRegistered
    {
        vm.startPrank(alice);
        bridge.depositETH{value: 1 ether}(bob);
        bridge.depositETH{value: 1 ether}(bob);
        bridge.depositETH{value: 1 ether}(bob);
        vm.stopPrank();

        assertEq(bridge.nonce(), 3);
    }

    /*//////////////////////////////////////////////////////////////
                        FUZZ / INVARIANTS
    //////////////////////////////////////////////////////////////*/

    // fuzz: depositETH — fee is always ≤ amount, nonce always increments
    function testFuzz_DepositETH_FeeAndNonce(uint96 amount, address recipient)
        public
        givenEthIsRegistered
    {
        vm.assume(amount > 0);
        vm.assume(recipient != address(0));
        vm.assume(recipient.code.length == 0); // avoid precompiles

        uint256 nonceBefore = bridge.nonce();

        (uint256 lpFee, uint256 protocolFee) = feeManager.calculateFee(amount);
        uint256 totalFee = lpFee + protocolFee;

        vm.deal(alice, amount);
        vm.prank(alice);
        bridge.depositETH{value: amount}(recipient);

        assertEq(bridge.nonce(), nonceBefore + 1);
        assertLe(totalFee, amount);
        assertEq(address(bridge).balance, amount);
    }

    // fuzz: depositToken — bridge holds exactly `amount` after deposit
    function testFuzz_DepositToken_HoldsCorrectAmount(uint128 amount, address recipient)
        public
        givenTokenIsRegistered
    {
        vm.assume(amount > 0);
        vm.assume(recipient != address(0));

        token.mint(alice, amount);

        vm.prank(alice);
        token.approve(address(bridge), amount);

        uint256 nonceBefore = bridge.nonce();
        uint256 bridgeBefore = token.balanceOf(address(bridge));

        vm.prank(alice);
        bridge.depositToken(address(token), recipient, amount);

        assertEq(bridge.nonce(), nonceBefore + 1);
        assertEq(token.balanceOf(address(bridge)), bridgeBefore + amount);
    }

    // fuzz: only owner can pause, unpause, or recover
    function testFuzz_OnlyOwnerCanAdminister(address caller) public {
        vm.assume(caller != owner);

        vm.startPrank(caller);

        vm.expectRevert();
        bridge.pause();

        vm.expectRevert();
        bridge.recoverFunds(address(0), caller, 1);

        vm.stopPrank();
    }

    // fuzz: no deposit succeeds when paused
    function testFuzz_NothingDepositableWhenPaused(uint96 amount, address recipient)
        public
        givenBridgeIsPaused
        givenEthIsRegistered
    {
        vm.assume(amount > 0);
        vm.assume(recipient != address(0));

        vm.deal(alice, amount);

        vm.expectRevert();
        vm.prank(alice);
        bridge.depositETH{value: amount}(recipient);
    }
}

// Expose Pausable events for expectEmit
interface Pausable {
    event Paused(address account);
    event Unpaused(address account);
}
