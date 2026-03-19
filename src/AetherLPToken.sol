// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

/**
 * @title  AetherLPToken
 * @notice ERC-20 LP token for the Aether Bridge protocol.
 *         Only the designated minter can mint or burn tokens.
 *         The underlying asset address is immutable after deployment.
 * @author Victor Okpukpan (https://x.com/victorokpukpan_)
 * @custom:security-contact vokpukpan@gmail.com
 */

import {ERC20}       from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import {Ownable2Step, Ownable} from "@openzeppelin/contracts/access/Ownable2Step.sol";

/*//////////////////////////////////////////////////////////////
                             CONTRACT
//////////////////////////////////////////////////////////////*/

contract AetherLPToken is ERC20, Ownable2Step {
    /*//////////////////////////////////////////////////////////////
                          STATE VARIABLES
    //////////////////////////////////////////////////////////////*/

    /// @notice Address of the underlying asset this LP token represents.
    address public immutable underlyingAsset;

    /// @notice Address authorised to mint and burn LP tokens.
    address public minter;

    /// @dev Decimal precision of the underlying asset; stored so decimals() matches it exactly.
    uint8 private immutable _decimals;

    /*//////////////////////////////////////////////////////////////
                              EVENTS
    //////////////////////////////////////////////////////////////*/

    event MinterUpdated(address indexed previousMinter, address indexed newMinter);

    /*//////////////////////////////////////////////////////////////
                              ERRORS
    //////////////////////////////////////////////////////////////*/

    error AetherLPToken__ZeroAddress();
    error AetherLPToken__NotMinter(address caller);

    /*//////////////////////////////////////////////////////////////
                             MODIFIERS
    //////////////////////////////////////////////////////////////*/

    modifier onlyMinter() {
        _onlyMinter();
        _;
    }

    /*//////////////////////////////////////////////////////////////
                            CONSTRUCTOR
    //////////////////////////////////////////////////////////////*/

    /// @param name_            ERC-20 token name (e.g. "Aether USDC LP").
    /// @param symbol_          ERC-20 token symbol (e.g. "aUSDC-LP").
    /// @param decimals_        Decimal precision of the underlying asset (e.g. 6 for USDC, 18 for ETH).
    /// @param underlyingAsset_ Address of the underlying asset (immutable).
    /// @param minter_          Initial minter address (typically the pool/vault).
    /// @param owner_           Initial owner who can transfer the minter role.
    constructor(
        string memory name_,
        string memory symbol_,
        uint8          decimals_,
        address underlyingAsset_,
        address minter_,
        address owner_
    ) ERC20(name_, symbol_) Ownable(owner_) {
        if (underlyingAsset_ == address(0)) revert AetherLPToken__ZeroAddress();
        if (minter_          == address(0)) revert AetherLPToken__ZeroAddress();

        _decimals       = decimals_;
        underlyingAsset = underlyingAsset_;
        minter          = minter_;

        emit MinterUpdated(address(0), minter_);
    }

    /*//////////////////////////////////////////////////////////////
                  USER-FACING READ-ONLY FUNCTIONS
    //////////////////////////////////////////////////////////////*/

    /// @notice Returns the decimal precision of the underlying asset.
    /// @dev    Overrides ERC20's hardcoded 18 so share accounting stays correct
    ///         for non-18-decimal tokens such as USDC (6) or WBTC (8).
    function decimals() public view override returns (uint8) {
        return _decimals;
    }

    /*//////////////////////////////////////////////////////////////
                  USER-FACING STATE-CHANGING FUNCTIONS
    //////////////////////////////////////////////////////////////*/

    /// @notice Mints `amount` LP tokens to `to`.
    function mint(address to, uint256 amount) external onlyMinter {
        _mint(to, amount);
    }

    /// @notice Burns `amount` LP tokens from `from`.
    function burn(address from, uint256 amount) external onlyMinter {
        _burn(from, amount);
    }

    /// @notice Transfers the minter role to `newMinter`.
    /// @dev    Only the owner (governance / multisig) can reassign the minter.
    function setMinter(address newMinter) external onlyOwner {
        if (newMinter == address(0)) revert AetherLPToken__ZeroAddress();
        emit MinterUpdated(minter, newMinter);
        minter = newMinter;
    }

    /*//////////////////////////////////////////////////////////////
                  INTERNAL READ-ONLY FUNCTIONS
    //////////////////////////////////////////////////////////////*/

    /// @dev Reverts when the caller is not the designated minter.
    ///      Extracted from the modifier to reduce bytecode duplication.
    function _onlyMinter() internal view {
        if (msg.sender != minter) revert AetherLPToken__NotMinter(msg.sender);
    }
}
