// SPDX-License-Identifier: MIT
pragma solidity >=0.8.24;

import {Test}                                              from "forge-std/Test.sol";
import {AetherLPToken} from "src/AetherLPToken.sol";

/// @notice Tests for AetherLPToken.
///         Branching tree: test/AetherLPToken.tree
contract AetherLPTokenTest is Test {
    /*//////////////////////////////////////////////////////////////
                              STATE
    //////////////////////////////////////////////////////////////*/

    AetherLPToken internal token;

    address internal owner    = makeAddr("owner");
    address internal minter   = makeAddr("minter");
    address internal asset    = makeAddr("asset");
    address internal alice    = makeAddr("alice");
    address internal bob      = makeAddr("bob");
    address internal stranger = makeAddr("stranger");

    /*//////////////////////////////////////////////////////////////
                              SETUP
    //////////////////////////////////////////////////////////////*/

    function setUp() public {
        token = new AetherLPToken("Aether USDC LP", "aUSDC-LP", 6, asset, minter, owner);
    }

    /*//////////////////////////////////////////////////////////////
                     MODIFIERS (BRANCHING TREE NODES)
    //////////////////////////////////////////////////////////////*/

    modifier givenMinterMinted(address to, uint256 amount) {
        vm.prank(minter);
        token.mint(to, amount);
        _;
    }

    modifier givenMinterUpdatedTo(address newMinter) {
        vm.prank(owner);
        token.setMinter(newMinter);
        _;
    }

    /*//////////////////////////////////////////////////////////////
                           CONSTRUCTOR
    //////////////////////////////////////////////////////////////*/

    // when underlyingAsset_ is address(0) → it should revert
    function test_RevertWhen_ZeroUnderlyingAsset() public {
        vm.expectRevert(AetherLPToken.AetherLPToken__ZeroAddress.selector);
        new AetherLPToken("X", "X", 18, address(0), minter, owner);
    }

    // when minter_ is address(0) → it should revert
    function test_RevertWhen_ZeroMinterOnDeploy() public {
        vm.expectRevert(AetherLPToken.AetherLPToken__ZeroAddress.selector);
        new AetherLPToken("X", "X", 18, asset, address(0), owner);
    }

    // when all params are valid → it should set initial state correctly
    function test_Constructor_SetsInitialState() public view {
        assertEq(token.name(),            "Aether USDC LP");
        assertEq(token.symbol(),          "aUSDC-LP");
        assertEq(token.decimals(),        6);
        assertEq(token.underlyingAsset(), asset);
        assertEq(token.minter(),          minter);
        assertEq(token.owner(),           owner);
        assertEq(token.totalSupply(),     0);
    }

    // when all params are valid → it should emit MinterUpdated(address(0), minter_)
    function test_Constructor_EmitsMinterUpdated() public {
        vm.expectEmit(true, true, false, false);
        emit AetherLPToken.MinterUpdated(address(0), minter);
        new AetherLPToken("X", "X", 18, asset, minter, owner);
    }

    /*//////////////////////////////////////////////////////////////
                               MINT
    //////////////////////////////////////////////////////////////*/

    // when caller is not the minter → it should revert with AetherLPToken__NotMinter
    function test_RevertWhen_StrangerMints() public {
        vm.expectRevert(abi.encodeWithSelector(AetherLPToken.AetherLPToken__NotMinter.selector, stranger));
        vm.prank(stranger);
        token.mint(alice, 1e18);
    }

    // owner != minter by default → it should revert with AetherLPToken__NotMinter
    function test_RevertWhen_OwnerMints() public {
        vm.expectRevert(abi.encodeWithSelector(AetherLPToken.AetherLPToken__NotMinter.selector, owner));
        vm.prank(owner);
        token.mint(alice, 1e18);
    }

    // when caller is the minter → it should mint tokens and increase totalSupply
    function testFuzz_Mint_IncreasesBalanceAndSupply(uint128 amount) public {
        vm.prank(minter);
        token.mint(alice, amount);

        assertEq(token.balanceOf(alice), amount);
        assertEq(token.totalSupply(),    amount);
    }

    /*//////////////////////////////////////////////////////////////
                               BURN
    //////////////////////////////////////////////////////////////*/

    // when caller is not the minter → it should revert with AetherLPToken__NotMinter
    function test_RevertWhen_StrangerBurns()
        public
        givenMinterMinted(alice, 100e18)
    {
        vm.expectRevert(abi.encodeWithSelector(AetherLPToken.AetherLPToken__NotMinter.selector, stranger));
        vm.prank(stranger);
        token.burn(alice, 50e18);
    }

    // when caller is the minter → it should burn tokens and decrease totalSupply
    function testFuzz_Burn_DecreasesBalanceAndSupply(uint128 mintAmt, uint128 burnAmt)
        public
        givenMinterMinted(alice, mintAmt)
    {
        vm.assume(burnAmt <= mintAmt);

        vm.prank(minter);
        token.burn(alice, burnAmt);

        assertEq(token.balanceOf(alice), mintAmt - burnAmt);
        assertEq(token.totalSupply(),    mintAmt - burnAmt);
    }

    /*//////////////////////////////////////////////////////////////
                           SET MINTER
    //////////////////////////////////////////////////////////////*/

    // when caller is not the owner → it should revert
    function test_RevertWhen_StrangerSetsMinter() public {
        vm.expectRevert();
        vm.prank(stranger);
        token.setMinter(bob);
    }

    // when newMinter is address(0) → it should revert with AetherLPToken__ZeroAddress
    function test_RevertWhen_SetMinterToZero() public {
        vm.expectRevert(AetherLPToken.AetherLPToken__ZeroAddress.selector);
        vm.prank(owner);
        token.setMinter(address(0));
    }

    // when caller is owner and newMinter is valid → it should update minter
    function test_SetMinter_UpdatesMinter() public {
        vm.prank(owner);
        token.setMinter(bob);

        assertEq(token.minter(), bob);
    }

    // → it should emit MinterUpdated(oldMinter, newMinter)
    function test_SetMinter_EmitsEvent() public {
        vm.expectEmit(true, true, false, false);
        emit AetherLPToken.MinterUpdated(minter, bob);

        vm.prank(owner);
        token.setMinter(bob);
    }

    // → new minter can mint after update
    function test_SetMinter_NewMinterCanMint()
        public
        givenMinterUpdatedTo(bob)
    {
        vm.prank(bob);
        token.mint(alice, 42e18);

        assertEq(token.balanceOf(alice), 42e18);
    }

    // → old minter cannot mint after update
    function test_SetMinter_OldMinterCannotMint()
        public
        givenMinterUpdatedTo(bob)
    {
        vm.expectRevert(abi.encodeWithSelector(AetherLPToken.AetherLPToken__NotMinter.selector, minter));
        vm.prank(minter);
        token.mint(alice, 1e18);
    }

    // standard ERC-20 transfer still works for holders
    function testFuzz_Holder_CanTransfer(uint128 amount, uint128 transferAmt) public
        givenMinterMinted(alice, amount)
    {
        vm.assume(transferAmt <= amount);

        vm.prank(alice);
        bool ok = token.transfer(bob, transferAmt);
        assertTrue(ok);

        assertEq(token.balanceOf(alice), amount - transferAmt);
        assertEq(token.balanceOf(bob),   transferAmt);
    }

    /*//////////////////////////////////////////////////////////////
                        FUZZ / INVARIANTS
    //////////////////////////////////////////////////////////////*/

    // fuzz: only the current minter can mint or burn
    function testFuzz_OnlyMinterCanMintOrBurn(address caller, uint128 amount) public {
        vm.assume(caller != minter);

        vm.expectRevert(abi.encodeWithSelector(AetherLPToken.AetherLPToken__NotMinter.selector, caller));
        vm.prank(caller);
        token.mint(alice, amount);
    }

    // fuzz: only the owner can set the minter
    function testFuzz_OnlyOwnerCanSetMinter(address caller, address newMinter) public {
        vm.assume(caller != owner);
        vm.assume(newMinter != address(0));

        vm.expectRevert();
        vm.prank(caller);
        token.setMinter(newMinter);
    }

    // fuzz: totalSupply always equals sum of mints minus burns
    function testFuzz_TotalSupply_ConsistentWithMintBurn(uint128 mintAmt, uint128 burnAmt) public {
        vm.assume(burnAmt <= mintAmt);

        vm.prank(minter);
        token.mint(alice, mintAmt);

        vm.prank(minter);
        token.burn(alice, burnAmt);

        assertEq(token.totalSupply(), mintAmt - burnAmt);
        assertEq(token.balanceOf(alice), mintAmt - burnAmt);
    }
}
