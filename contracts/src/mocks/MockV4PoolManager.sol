// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";

/// @title MockV4PoolManager
/// @notice Local Uniswap v4 PoolManager stand-in capturing post-auction pool initialization & liquidity positions.
contract MockV4PoolManager {
    using SafeERC20 for IERC20;

    struct PoolPosition {
        address currency;
        address token;
        uint24 fee;
        int24 tickSpacing;
        uint160 sqrtPriceX96;
        int24 tickLower;
        int24 tickUpper;
        uint256 currencyAmount;
        uint256 tokenAmount;
        address lpOwner;
    }

    uint256 public nextPositionId = 1;
    mapping(uint256 => PoolPosition) public poolPositions;

    event PoolInitializedAndLiquidityAdded(
        uint256 indexed positionId,
        address indexed token,
        address indexed lpOwner,
        uint160 sqrtPriceX96,
        int24 tickLower,
        int24 tickUpper,
        uint256 currencyAmount,
        uint256 tokenAmount
    );

    function seedPoolLiquidity(
        address currency,
        address token,
        uint24 fee,
        int24 tickSpacing,
        uint160 sqrtPriceX96,
        int24 tickLower,
        int24 tickUpper,
        uint256 currencyAmount,
        uint256 tokenAmount,
        address lpOwner
    ) external payable returns (uint256 positionId) {
        IERC20(token).safeTransferFrom(msg.sender, address(this), tokenAmount);
        positionId = nextPositionId++;
        poolPositions[positionId] = PoolPosition({
            currency: currency,
            token: token,
            fee: fee,
            tickSpacing: tickSpacing,
            sqrtPriceX96: sqrtPriceX96,
            tickLower: tickLower,
            tickUpper: tickUpper,
            currencyAmount: currencyAmount,
            tokenAmount: tokenAmount,
            lpOwner: lpOwner
        });

        emit PoolInitializedAndLiquidityAdded(
            positionId,
            token,
            lpOwner,
            sqrtPriceX96,
            tickLower,
            tickUpper,
            currencyAmount,
            tokenAmount
        );
    }
}
