// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

/**
 * @title  TokenRegistry
 * @notice Maintains the set of tokens the Aether Bridge supports and maps each
 *         source-chain token address to its destination-chain equivalent.
 *
 *   • address(0) is the canonical sentinel for native ETH on either side.
 *   • Only the owner (governance / multisig) may register or remove tokens.
 *   • Each source token may map to exactly one destination token address.
 *
 * @author Victor Okpukpan (https://x.com/victorokpukpan_)
 * @custom:security-contact vokpukpan@gmail.com
 */

import {Ownable2Step, Ownable} from "@openzeppelin/contracts/access/Ownable2Step.sol";

/*//////////////////////////////////////////////////////////////
                             CONTRACT
//////////////////////////////////////////////////////////////*/

contract TokenRegistry is Ownable2Step {
    /*//////////////////////////////////////////////////////////////
                          STATE VARIABLES
    //////////////////////////////////////////////////////////////*/

    /// @dev source token → destination token mapping.
    ///      Both sides may be address(0) to represent native ETH.
    mapping(address => address) private _destToken;

    /// @dev Tracks which source tokens are currently registered.
    mapping(address => bool) private _supported;

    /// @dev Ordered list of all registered source tokens (for enumeration).
    address[] private _tokenList;

    /*//////////////////////////////////////////////////////////////
                              EVENTS
    //////////////////////////////////////////////////////////////*/

    event TokenRegistered(address indexed sourceToken, address indexed destToken);
    event TokenRemoved(address indexed sourceToken);

    /*//////////////////////////////////////////////////////////////
                              ERRORS
    //////////////////////////////////////////////////////////////*/

    error TokenRegistry__TokenAlreadyRegistered(address token);
    error TokenRegistry__TokenNotRegistered(address token);

    /*//////////////////////////////////////////////////////////////
                            CONSTRUCTOR
    //////////////////////////////////////////////////////////////*/

    /// @param owner_ Address that can register / remove tokens (governance / multisig).
    constructor(address owner_) Ownable(owner_) {}

    /*//////////////////////////////////////////////////////////////
                  USER-FACING STATE-CHANGING FUNCTIONS
    //////////////////////////////////////////////////////////////*/

    /// @notice Registers `sourceToken` and records its destination-chain counterpart.
    /// @param  sourceToken  Source-chain token address; use address(0) for native ETH.
    /// @param  destToken    Destination-chain token address; use address(0) for native ETH.
    /// @dev    Updating an existing token mapping is a two-step operation: call
    ///         `removeToken(sourceToken)` first, then call `registerToken` again with
    ///         the new destination address.  This is intentional behaviour for v1 —
    ///         it makes mapping changes explicit governance actions and prevents
    ///         accidental overwrites of live bridge routes.
    function registerToken(address sourceToken, address destToken) external onlyOwner {
        if (_supported[sourceToken]) revert TokenRegistry__TokenAlreadyRegistered(sourceToken);

        _supported[sourceToken] = true;
        _destToken[sourceToken] = destToken;
        _tokenList.push(sourceToken);

        emit TokenRegistered(sourceToken, destToken);
    }

    /// @notice Removes `sourceToken` from the registry.
    /// @param  sourceToken Source-chain token address to deregister.
    function removeToken(address sourceToken) external onlyOwner {
        if (!_supported[sourceToken]) revert TokenRegistry__TokenNotRegistered(sourceToken);

        _supported[sourceToken] = false;
        delete _destToken[sourceToken];

        // Swap-and-pop to keep the list compact (O(n) scan is acceptable for
        // governance-only operations on a small list).
        uint256 len = _tokenList.length;
        for (uint256 i; i < len; ) {
            if (_tokenList[i] == sourceToken) {
                _tokenList[i] = _tokenList[len - 1];
                _tokenList.pop();
                break;
            }
            unchecked { ++i; }
        }

        emit TokenRemoved(sourceToken);
    }

    /*//////////////////////////////////////////////////////////////
                  USER-FACING READ-ONLY FUNCTIONS
    //////////////////////////////////////////////////////////////*/

    /// @notice Returns true when `sourceToken` is currently registered.
    /// @param  sourceToken Source-chain token address (use address(0) for native ETH).
    function isSupported(address sourceToken) external view returns (bool supported) {
        supported = _supported[sourceToken];
    }

    /// @notice Returns the destination-chain token address mapped to `sourceToken`.
    /// @param  sourceToken Source-chain token address (use address(0) for native ETH).
    /// @dev    Reverts if the token is not registered; callers should check
    ///         `isSupported` first or handle the revert.
    function getDestToken(address sourceToken) external view returns (address destToken) {
        if (!_supported[sourceToken]) revert TokenRegistry__TokenNotRegistered(sourceToken);
        destToken = _destToken[sourceToken];
    }

    /// @notice Returns the full list of registered source-token addresses.
    /// @dev    Intended for off-chain enumeration; avoid calling on-chain in loops.
    function registeredTokens() external view returns (address[] memory) {
        return _tokenList;
    }
}
