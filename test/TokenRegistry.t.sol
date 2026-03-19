// SPDX-License-Identifier: MIT
pragma solidity >=0.8.24;

import {Test}                                                                                        from "forge-std/Test.sol";
import {TokenRegistry} from "src/TokenRegistry.sol";

/// @notice Tests for TokenRegistry.
///         Branching tree: test/TokenRegistry.tree
contract TokenRegistryTest is Test {
    /*//////////////////////////////////////////////////////////////
                              STATE
    //////////////////////////////////////////////////////////////*/

    TokenRegistry internal registry;

    address internal owner    = makeAddr("owner");
    address internal stranger = makeAddr("stranger");

    address internal srcA  = makeAddr("srcA");
    address internal srcB  = makeAddr("srcB");
    address internal destA = makeAddr("destA");
    address internal destB = makeAddr("destB");

    /*//////////////////////////////////////////////////////////////
                              SETUP
    //////////////////////////////////////////////////////////////*/

    function setUp() public {
        registry = new TokenRegistry(owner);
    }

    /*//////////////////////////////////////////////////////////////
                     MODIFIERS (BRANCHING TREE NODES)
    //////////////////////////////////////////////////////////////*/

    modifier givenTokenAIsRegistered() {
        vm.prank(owner);
        registry.registerToken(srcA, destA);
        _;
    }

    modifier givenTokenBIsRegistered() {
        vm.prank(owner);
        registry.registerToken(srcB, destB);
        _;
    }

    modifier givenTokenAIsRemoved() {
        vm.prank(owner);
        registry.removeToken(srcA);
        _;
    }

    /*//////////////////////////////////////////////////////////////
                         DEPLOYMENT
    //////////////////////////////////////////////////////////////*/

    function test_InitialState() public view {
        assertEq(registry.owner(), owner);
        assertEq(registry.registeredTokens().length, 0);
    }

    /*//////////////////////////////////////////////////////////////
                         registerToken
    //////////////////////////////////////////////////////////////*/

    // when caller is not the owner → it should revert
    function test_RevertWhen_StrangerRegistersToken() public {
        vm.expectRevert();
        vm.prank(stranger);
        registry.registerToken(srcA, destA);
    }

    // when caller is owner, when sourceToken is already registered
    // → it should revert with TokenAlreadyRegistered
    function test_RevertWhen_RegisterAlreadyRegisteredToken()
        public
        givenTokenAIsRegistered
    {
        vm.expectRevert(
            abi.encodeWithSelector(TokenRegistry.TokenRegistry__TokenAlreadyRegistered.selector, srcA)
        );
        vm.prank(owner);
        registry.registerToken(srcA, destA);
    }

    // when caller is owner, when not already registered
    // → it should mark the token as supported
    function test_RegisterToken_MarksTokenSupported() public {
        vm.prank(owner);
        registry.registerToken(srcA, destA);

        assertTrue(registry.isSupported(srcA));
    }

    // → it should record the destination token mapping
    function test_RegisterToken_RecordsDestMapping() public {
        vm.prank(owner);
        registry.registerToken(srcA, destA);

        assertEq(registry.getDestToken(srcA), destA);
    }

    // → it should append sourceToken to the registered list
    function test_RegisterToken_AppendsToList() public {
        vm.prank(owner);
        registry.registerToken(srcA, destA);

        address[] memory list = registry.registeredTokens();
        assertEq(list.length, 1);
        assertEq(list[0], srcA);
    }

    // → it should emit TokenRegistered
    function test_RegisterToken_EmitsEvent() public {
        vm.expectEmit(true, true, false, false);
        emit TokenRegistry.TokenRegistered(srcA, destA);

        vm.prank(owner);
        registry.registerToken(srcA, destA);
    }

    // given sourceToken is address(0) (native ETH sentinel)
    // → it should register and be queryable
    function test_RegisterToken_NativeEthSentinel() public {
        vm.prank(owner);
        registry.registerToken(address(0), address(0));

        assertTrue(registry.isSupported(address(0)));
        assertEq(registry.getDestToken(address(0)), address(0));
    }

    // given sourceToken maps to a non-zero dest while src is address(0)
    function test_RegisterToken_NativeEthToERC20() public {
        vm.prank(owner);
        registry.registerToken(address(0), destA);

        assertEq(registry.getDestToken(address(0)), destA);
    }

    /*//////////////////////////////////////////////////////////////
                         removeToken
    //////////////////////////////////////////////////////////////*/

    // when caller is not the owner → it should revert
    function test_RevertWhen_StrangerRemovesToken()
        public
        givenTokenAIsRegistered
    {
        vm.expectRevert();
        vm.prank(stranger);
        registry.removeToken(srcA);
    }

    // when caller is owner, when sourceToken is not registered
    // → it should revert with TokenNotRegistered
    function test_RevertWhen_RemoveUnregisteredToken() public {
        vm.expectRevert(
            abi.encodeWithSelector(TokenRegistry.TokenRegistry__TokenNotRegistered.selector, srcA)
        );
        vm.prank(owner);
        registry.removeToken(srcA);
    }

    // when caller is owner, when registered → it should mark token unsupported
    function test_RemoveToken_MarksUnsupported()
        public
        givenTokenAIsRegistered
    {
        vm.prank(owner);
        registry.removeToken(srcA);

        assertFalse(registry.isSupported(srcA));
    }

    // when caller is owner, when registered → it should clear the dest mapping
    function test_RemoveToken_ClearsDestMapping()
        public
        givenTokenAIsRegistered
    {
        vm.prank(owner);
        registry.removeToken(srcA);

        vm.expectRevert(
            abi.encodeWithSelector(TokenRegistry.TokenRegistry__TokenNotRegistered.selector, srcA)
        );
        registry.getDestToken(srcA);
    }

    // when caller is owner, when registered → it should remove from list
    function test_RemoveToken_RemovesFromList()
        public
        givenTokenAIsRegistered
    {
        vm.prank(owner);
        registry.removeToken(srcA);

        assertEq(registry.registeredTokens().length, 0);
    }

    // swap-and-pop: removing a non-last element keeps remaining tokens intact
    function test_RemoveToken_SwapAndPopPreservesOthers()
        public
        givenTokenAIsRegistered   // index 0
        givenTokenBIsRegistered   // index 1
    {
        vm.prank(owner);
        registry.removeToken(srcA);   // swap srcB into slot 0, pop

        address[] memory list = registry.registeredTokens();
        assertEq(list.length, 1);
        assertEq(list[0], srcB);
        assertTrue(registry.isSupported(srcB));
        assertEq(registry.getDestToken(srcB), destB);
    }

    // removing the last element in the list
    function test_RemoveToken_LastElement()
        public
        givenTokenAIsRegistered
        givenTokenBIsRegistered
    {
        vm.prank(owner);
        registry.removeToken(srcB);  // last element — no swap needed

        address[] memory list = registry.registeredTokens();
        assertEq(list.length, 1);
        assertEq(list[0], srcA);
    }

    // → it should emit TokenRemoved
    function test_RemoveToken_EmitsEvent()
        public
        givenTokenAIsRegistered
    {
        vm.expectEmit(true, false, false, false);
        emit TokenRegistry.TokenRemoved(srcA);

        vm.prank(owner);
        registry.removeToken(srcA);
    }

    /*//////////////////////////////////////////////////////////////
                         isSupported
    //////////////////////////////////////////////////////////////*/

    // when token is not registered → it should return false
    function test_IsSupported_ReturnsFalse_WhenNotRegistered() public view {
        assertFalse(registry.isSupported(srcA));
    }

    // when token is registered → it should return true
    function test_IsSupported_ReturnsTrue_WhenRegistered()
        public
        givenTokenAIsRegistered
    {
        assertTrue(registry.isSupported(srcA));
    }

    // when token was registered then removed → it should return false
    function test_IsSupported_ReturnsFalse_AfterRemoval()
        public
        givenTokenAIsRegistered
        givenTokenAIsRemoved
    {
        assertFalse(registry.isSupported(srcA));
    }

    /*//////////////////////////////////////////////////////////////
                         getDestToken
    //////////////////////////////////////////////////////////////*/

    // when token is not registered → it should revert with TokenNotRegistered
    function test_RevertWhen_GetDestOfUnregisteredToken() public {
        vm.expectRevert(
            abi.encodeWithSelector(TokenRegistry.TokenRegistry__TokenNotRegistered.selector, srcA)
        );
        registry.getDestToken(srcA);
    }

    // when token is registered → it should return the mapped destination address
    function test_GetDestToken_ReturnsCorrectMapping()
        public
        givenTokenAIsRegistered
    {
        assertEq(registry.getDestToken(srcA), destA);
    }

    // given sourceToken is address(0) (native ETH sentinel)
    // → it should return the mapped destination address (may also be address(0))
    function test_GetDestToken_ReturnsZeroAddress_ForNativeEthToNativeEth() public {
        vm.prank(owner);
        registry.registerToken(address(0), address(0));

        assertEq(registry.getDestToken(address(0)), address(0));
    }

    /*//////////////////////////////////////////////////////////////
                         registeredTokens
    //////////////////////////////////////////////////////////////*/

    // when no tokens are registered → it should return an empty array
    function test_RegisteredTokens_EmptyOnDeploy() public view {
        assertEq(registry.registeredTokens().length, 0);
    }

    // when tokens are registered → it should return all source token addresses
    function test_RegisteredTokens_ReturnsAllTokens()
        public
        givenTokenAIsRegistered
        givenTokenBIsRegistered
    {
        address[] memory list = registry.registeredTokens();
        assertEq(list.length, 2);
    }

    // after a token is removed → it should exclude the removed token
    function test_RegisteredTokens_ExcludesRemovedToken()
        public
        givenTokenAIsRegistered
        givenTokenBIsRegistered
        givenTokenAIsRemoved
    {
        address[] memory list = registry.registeredTokens();
        assertEq(list.length, 1);
        assertFalse(registry.isSupported(srcA));
        assertTrue(registry.isSupported(srcB));
    }

    /*//////////////////////////////////////////////////////////////
                    RE-REGISTRATION AFTER REMOVAL
    //////////////////////////////////////////////////////////////*/

    function test_CanReregisterAfterRemoval()
        public
        givenTokenAIsRegistered
        givenTokenAIsRemoved
    {
        address newDest = makeAddr("newDest");
        vm.prank(owner);
        registry.registerToken(srcA, newDest);

        assertTrue(registry.isSupported(srcA));
        assertEq(registry.getDestToken(srcA), newDest);
    }

    /*//////////////////////////////////////////////////////////////
                              FUZZ
    //////////////////////////////////////////////////////////////*/

    // stateless fuzz: any (src, dest) pair registers and queries correctly
    function testFuzz_RegisterAndQuery(address src, address dest) public {
        vm.prank(owner);
        registry.registerToken(src, dest);

        assertTrue(registry.isSupported(src));
        assertEq(registry.getDestToken(src), dest);

        address[] memory list = registry.registeredTokens();
        assertEq(list.length, 1);
        assertEq(list[0], src);
    }

    // stateless fuzz: register then remove leaves no trace
    function testFuzz_RegisterThenRemove(address src, address dest) public {
        vm.prank(owner);
        registry.registerToken(src, dest);

        vm.prank(owner);
        registry.removeToken(src);

        assertFalse(registry.isSupported(src));
        assertEq(registry.registeredTokens().length, 0);
    }

    // stateless fuzz: only owner may register
    function testFuzz_OnlyOwnerCanRegister(address caller, address src, address dest) public {
        vm.assume(caller != owner);

        vm.expectRevert();
        vm.prank(caller);
        registry.registerToken(src, dest);
    }

    // stateless fuzz: only owner may remove
    function testFuzz_OnlyOwnerCanRemove(address caller, address src, address dest) public {
        vm.assume(caller != owner);

        vm.prank(owner);
        registry.registerToken(src, dest);

        vm.expectRevert();
        vm.prank(caller);
        registry.removeToken(src);
    }

    // stateless fuzz: fee components never sum above total (isSupported is pure boolean)
    function testFuzz_DoubleRegisterReverts(address src, address dest) public {
        vm.prank(owner);
        registry.registerToken(src, dest);

        vm.expectRevert(
            abi.encodeWithSelector(TokenRegistry.TokenRegistry__TokenAlreadyRegistered.selector, src)
        );
        vm.prank(owner);
        registry.registerToken(src, dest);
    }

    // stateless fuzz: removing unregistered address always reverts
    function testFuzz_RemoveUnregisteredReverts(address src) public {
        vm.assume(!registry.isSupported(src));

        vm.expectRevert(
            abi.encodeWithSelector(TokenRegistry.TokenRegistry__TokenNotRegistered.selector, src)
        );
        vm.prank(owner);
        registry.removeToken(src);
    }
}
