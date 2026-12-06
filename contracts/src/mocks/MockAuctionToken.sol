// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";

/// @title MockAuctionToken
/// @notice Mintable ERC-20 token used for local CCA auction and Uniswap v4 liquidity demos.
contract MockAuctionToken is ERC20 {
    constructor(string memory name_, string memory symbol_, uint256 initialSupply, address recipient)
        ERC20(name_, symbol_)
    {
        _mint(recipient, initialSupply);
    }
}
