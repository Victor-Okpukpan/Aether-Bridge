// SPDX-License-Identifier: MIT
pragma solidity >=0.8.24;

import {Test} from "forge-std/Test.sol";

import {DestinationBridge, RelayCompleted, RelayerUpdated} from "src/DestinationBridge.sol";
import {TokenRegistry} from "src/TokenRegistry.sol";

/// @dev Lightweight stand-in for LiquidityPool that records the last `release` call.
///      Using a mock keeps the test isolated to DestinationBridge behaviour and avoids
///      the complex setup that a real LiquidityPool requires (LP tokens, reserves, etc.).
contract MockLiquidityPool {
    address public lastToken;
    address public lastRecipient;
    uint256 public lastAmount;
    uint256 public releaseCallCount;

    function release(address token, address recipient, uint256 amount) external {
        lastToken      = token;
        lastRecipient  = recipient;
        lastAmount     = amount;
        releaseCallCount += 1;
    }
}

/// @notice Tests for DestinationBridge.
///         Branching tree: test/DestinationBridge.tree
contract DestinationBridgeTest is Test {
    /*//////////////////////////////////////////////////////////////
                              STATE
    //////////////////////////////////////////////////////////////*/

    DestinationBridge  internal bridge;
    TokenRegistry      internal registry;
    MockLiquidityPool  internal pool;

    address internal owner    = makeAddr("owner");
    address internal relayer  = makeAddr("relayer");
    address internal alice    = makeAddr("alice");   // recipient
    address internal stranger = makeAddr("stranger");
    address internal newRelay = makeAddr("newRelayer");

    // Fixture token addresses
    address internal srcToken  = makeAddr("srcToken");
    address internal destToken = makeAddr("destToken");

    bytes32 internal constant SOURCE_TX = keccak256("sourceTx");

    /*//////////////////////////////////////////////////////////////
                              SETUP
    //////////////////////////////////////////////////////////////*/

    function setUp() public {
        registry = new TokenRegistry(owner);
        pool     = new MockLiquidityPool();
        bridge   = new DestinationBridge(
            address(registry),
            address(pool),
            relayer,
            owner
        );
    }

    /*//////////////////////////////////////////////////////////////
                     MODIFIERS (BRANCHING TREE NODES)
    //////////////////////////////////////////////////////////////*/

    modifier givenTokenRegistered() {
        vm.prank(owner);
        registry.registerToken(srcToken, destToken);
        _;
    }

    modifier givenEthRegistered() {
        vm.prank(owner);
        registry.registerToken(address(0), address(0));
        _;
    }

    modifier givenNonceRelayed(uint256 nonce) {
        vm.prank(owner);
        registry.registerToken(srcToken, destToken);

        vm.prank(relayer);
        bridge.relay(srcToken, alice, 1e18, nonce, SOURCE_TX);
        _;
    }

    modifier givenRelayerRotatedTo(address newRelayer_) {
        vm.prank(owner);
        bridge.setRelayer(newRelayer_);
        _;
    }

    /*//////////////////////////////////////////////////////////////
                           CONSTRUCTOR
    //////////////////////////////////////////////////////////////*/

    // when tokenRegistry_ is address(0) → it should revert
    function test_RevertWhen_ZeroTokenRegistry() public {
        vm.expectRevert(DestinationBridge.DestinationBridge__ZeroAddress.selector);
        new DestinationBridge(address(0), address(pool), relayer, owner);
    }

    // when liquidityPool_ is address(0) → it should revert
    function test_RevertWhen_ZeroLiquidityPool() public {
        vm.expectRevert(DestinationBridge.DestinationBridge__ZeroAddress.selector);
        new DestinationBridge(address(registry), address(0), relayer, owner);
    }

    // when relayer_ is address(0) → it should revert
    function test_RevertWhen_ZeroRelayerOnDeploy() public {
        vm.expectRevert(DestinationBridge.DestinationBridge__ZeroAddress.selector);
        new DestinationBridge(address(registry), address(pool), address(0), owner);
    }

    // when all params valid → it should set initial state correctly
    function test_Constructor_SetsInitialState() public view {
        assertEq(address(bridge.TOKEN_REGISTRY()), address(registry));
        assertEq(address(bridge.LIQUIDITY_POOL()),  address(pool));
        assertEq(bridge.relayer(),                  relayer);
        assertEq(bridge.owner(),                    owner);
    }

    // when all params valid → it should emit RelayerUpdated(address(0), relayer_)
    function test_Constructor_EmitsRelayerUpdated() public {
        vm.expectEmit(true, true, false, false);
        emit RelayerUpdated(address(0), relayer);
        new DestinationBridge(address(registry), address(pool), relayer, owner);
    }

    /*//////////////////////////////////////////////////////////////
                              relay
    //////////////////////////////////////////////////////////////*/

    // when caller is not the relayer → it should revert with DestinationBridge__NotRelayer
    function test_RevertWhen_StrangerRelays()
        public
        givenTokenRegistered
    {
        vm.expectRevert(
            abi.encodeWithSelector(DestinationBridge.DestinationBridge__NotRelayer.selector, stranger)
        );
        vm.prank(stranger);
        bridge.relay(srcToken, alice, 1e18, 1, SOURCE_TX);
    }

    // owner is not the relayer by default → it should revert
    function test_RevertWhen_OwnerRelays()
        public
        givenTokenRegistered
    {
        vm.expectRevert(
            abi.encodeWithSelector(DestinationBridge.DestinationBridge__NotRelayer.selector, owner)
        );
        vm.prank(owner);
        bridge.relay(srcToken, alice, 1e18, 1, SOURCE_TX);
    }

    // when recipient is address(0) → it should revert with DestinationBridge__ZeroAddress
    function test_RevertWhen_ZeroRecipient()
        public
        givenTokenRegistered
    {
        vm.expectRevert(DestinationBridge.DestinationBridge__ZeroAddress.selector);
        vm.prank(relayer);
        bridge.relay(srcToken, address(0), 1e18, 1, SOURCE_TX);
    }

    // when amount is 0 → it should revert with DestinationBridge__ZeroAmount
    function test_RevertWhen_ZeroAmount()
        public
        givenTokenRegistered
    {
        vm.expectRevert(DestinationBridge.DestinationBridge__ZeroAmount.selector);
        vm.prank(relayer);
        bridge.relay(srcToken, alice, 0, 1, SOURCE_TX);
    }

    // when nonce already processed → it should revert with DestinationBridge__NonceAlreadyProcessed
    function test_RevertWhen_NonceAlreadyProcessed()
        public
        givenNonceRelayed(42)
    {
        vm.expectRevert(
            abi.encodeWithSelector(DestinationBridge.DestinationBridge__NonceAlreadyProcessed.selector, 42)
        );
        vm.prank(relayer);
        bridge.relay(srcToken, alice, 1e18, 42, SOURCE_TX);
    }

    // when sourceToken not in registry → TokenRegistry__TokenNotRegistered bubbles up
    function test_RevertWhen_TokenNotRegistered() public {
        vm.expectRevert(
            abi.encodeWithSelector(TokenRegistry.TokenRegistry__TokenNotRegistered.selector, srcToken)
        );
        vm.prank(relayer);
        bridge.relay(srcToken, alice, 1e18, 1, SOURCE_TX);
    }

    // happy path — nonce is marked processed
    function test_Relay_MarksNonceProcessed()
        public
        givenTokenRegistered
    {
        assertFalse(bridge.isProcessed(1));

        vm.prank(relayer);
        bridge.relay(srcToken, alice, 1e18, 1, SOURCE_TX);

        assertTrue(bridge.isProcessed(1));
    }

    // happy path — resolves destToken and calls pool.release with correct args
    function test_Relay_CallsPoolRelease()
        public
        givenTokenRegistered
    {
        vm.prank(relayer);
        bridge.relay(srcToken, alice, 2e18, 7, SOURCE_TX);

        assertEq(pool.lastToken(),     destToken);
        assertEq(pool.lastRecipient(), alice);
        assertEq(pool.lastAmount(),    2e18);
        assertEq(pool.releaseCallCount(), 1);
    }

    // happy path — emits RelayCompleted with correct fields
    function test_Relay_EmitsRelayCompleted()
        public
        givenTokenRegistered
    {
        vm.expectEmit(true, true, true, true);
        emit RelayCompleted(destToken, alice, 5, 1e18, SOURCE_TX);

        vm.prank(relayer);
        bridge.relay(srcToken, alice, 1e18, 5, SOURCE_TX);
    }

    // native ETH relay (address(0) → address(0)) succeeds
    function test_Relay_NativeEth()
        public
        givenEthRegistered
    {
        vm.prank(relayer);
        bridge.relay(address(0), alice, 3 ether, 1, SOURCE_TX);

        assertTrue(bridge.isProcessed(1));
        assertEq(pool.lastToken(),    address(0));
        assertEq(pool.lastAmount(),   3 ether);
    }

    /*//////////////////////////////////////////////////////////////
                           setRelayer
    //////////////////////////////////////////////////////////////*/

    // when caller is not the owner → it should revert
    function test_RevertWhen_StrangerSetsRelayer() public {
        vm.expectRevert();
        vm.prank(stranger);
        bridge.setRelayer(newRelay);
    }

    // when newRelayer is address(0) → it should revert
    function test_RevertWhen_SetRelayerToZero() public {
        vm.expectRevert(DestinationBridge.DestinationBridge__ZeroAddress.selector);
        vm.prank(owner);
        bridge.setRelayer(address(0));
    }

    // when valid → it should update relayer and emit RelayerUpdated
    function test_SetRelayer_UpdatesRelayer() public {
        vm.expectEmit(true, true, false, false);
        emit RelayerUpdated(relayer, newRelay);

        vm.prank(owner);
        bridge.setRelayer(newRelay);

        assertEq(bridge.relayer(), newRelay);
    }

    // after rotation the old relayer should be rejected
    function test_SetRelayer_OldRelayerRejected()
        public
        givenRelayerRotatedTo(newRelay)
        givenTokenRegistered
    {
        vm.expectRevert(
            abi.encodeWithSelector(DestinationBridge.DestinationBridge__NotRelayer.selector, relayer)
        );
        vm.prank(relayer);
        bridge.relay(srcToken, alice, 1e18, 1, SOURCE_TX);
    }

    // after rotation the new relayer should succeed
    function test_SetRelayer_NewRelayerCanRelay()
        public
        givenRelayerRotatedTo(newRelay)
        givenTokenRegistered
    {
        vm.prank(newRelay);
        bridge.relay(srcToken, alice, 1e18, 1, SOURCE_TX);

        assertTrue(bridge.isProcessed(1));
    }

    /*//////////////////////////////////////////////////////////////
                           isProcessed
    //////////////////////////////////////////////////////////////*/

    // unrelayed nonce → returns false
    function test_IsProcessed_ReturnsFalse_WhenUnrelayed() public view {
        assertFalse(bridge.isProcessed(99));
    }

    // relayed nonce → returns true
    function test_IsProcessed_ReturnsTrue_AfterRelay()
        public
        givenNonceRelayed(99)
    {
        assertTrue(bridge.isProcessed(99));
    }

    /*//////////////////////////////////////////////////////////////
                        FUZZ / INVARIANTS
    //////////////////////////////////////////////////////////////*/

    // fuzz: the same nonce must never be accepted twice
    function testFuzz_Nonce_CannotBeReplayed(uint256 nonce, uint256 amount, address recipient)
        public
        givenTokenRegistered
    {
        vm.assume(recipient != address(0));
        vm.assume(amount > 0);

        vm.prank(relayer);
        bridge.relay(srcToken, recipient, amount, nonce, SOURCE_TX);

        vm.expectRevert(
            abi.encodeWithSelector(DestinationBridge.DestinationBridge__NonceAlreadyProcessed.selector, nonce)
        );
        vm.prank(relayer);
        bridge.relay(srcToken, recipient, amount, nonce, SOURCE_TX);
    }

    // fuzz: only the designated relayer can call relay
    function testFuzz_OnlyRelayerCanRelay(address caller)
        public
        givenTokenRegistered
    {
        vm.assume(caller != relayer);

        vm.expectRevert(
            abi.encodeWithSelector(DestinationBridge.DestinationBridge__NotRelayer.selector, caller)
        );
        vm.prank(caller);
        bridge.relay(srcToken, alice, 1e18, 1, SOURCE_TX);
    }

    // fuzz: only the owner can rotate the relayer
    function testFuzz_OnlyOwnerCanSetRelayer(address caller, address newRelayer_) public {
        vm.assume(caller  != owner);
        vm.assume(newRelayer_ != address(0));

        vm.expectRevert();
        vm.prank(caller);
        bridge.setRelayer(newRelayer_);
    }

    // fuzz: pool.release is called exactly once per unique nonce
    function testFuzz_Relay_CallsPoolExactlyOnce(
        uint256 nonce,
        uint96  amount,
        address recipient
    )
        public
        givenTokenRegistered
    {
        vm.assume(recipient != address(0));
        vm.assume(amount > 0);

        uint256 callsBefore = pool.releaseCallCount();

        vm.prank(relayer);
        bridge.relay(srcToken, recipient, amount, nonce, SOURCE_TX);

        assertEq(pool.releaseCallCount(), callsBefore + 1);
    }

    // fuzz: isProcessed always reflects relay history correctly
    function testFuzz_IsProcessed_ReflectsState(uint256 nonce)
        public
        givenTokenRegistered
    {
        assertFalse(bridge.isProcessed(nonce));

        vm.prank(relayer);
        bridge.relay(srcToken, alice, 1e18, nonce, SOURCE_TX);

        assertTrue(bridge.isProcessed(nonce));
    }
}
