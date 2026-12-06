// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";

interface IV4PoolManagerMinimal {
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
    ) external payable returns (uint256 positionId);
}

/// @title PolicyBidLiquidityAdapter
/// @notice Sensitive post-auction Uniswap v4 liquidity seeding target.
/// @dev Designed to sit exclusively behind Bloxchain BasicAccount's 1–90 day time-locked
///      `executeWithTimeLock` -> `approveTimeLockExecution` approval queue so autonomous
///      bidding sub-agents cannot move claimed tokens or treasury ETH into LP positions unilaterally.
contract PolicyBidLiquidityAdapter {
    using SafeERC20 for IERC20;

    struct SeededPosition {
        uint256 positionId;
        address vault;
        address auction;
        address token;
        uint256 tokenAmount;
        uint256 currencyAmount;
        uint160 sqrtPriceX96;
        int24 tickLower;
        int24 tickUpper;
        uint256 timestamp;
    }

    IV4PoolManagerMinimal public immutable poolManager;
    SeededPosition[] public positions;

    error ZeroPoolManager();
    error InvalidLiquidityAmounts();

    event UniswapV4LiquiditySeeded(
        uint256 indexed positionId,
        address indexed vault,
        address indexed auction,
        address token,
        uint256 tokenAmount,
        uint256 currencyAmount,
        uint160 sqrtPriceX96,
        int24 tickLower,
        int24 tickUpper
    );

    constructor(address poolManager_) {
        if (poolManager_ == address(0)) revert ZeroPoolManager();
        poolManager = IV4PoolManagerMinimal(poolManager_);
    }

    /// @notice Seeds a Uniswap v4 pool using claimed CCA tokens approved by `msg.sender` (the BasicAccount vault) and attached ETH.
    function seedLiquidity(
        address auction,
        address token,
        uint256 tokenAmount,
        uint160 sqrtPriceX96,
        int24 tickLower,
        int24 tickUpper
    ) external payable returns (uint256 positionId) {
        if (tokenAmount == 0 || msg.value == 0) revert InvalidLiquidityAmounts();

        IERC20(token).safeTransferFrom(msg.sender, address(this), tokenAmount);
        IERC20(token).forceApprove(address(poolManager), tokenAmount);

        positionId = poolManager.seedPoolLiquidity{value: msg.value}(
            address(0),
            token,
            3000,
            60,
            sqrtPriceX96,
            tickLower,
            tickUpper,
            msg.value,
            tokenAmount,
            msg.sender
        );

        positions.push(
            SeededPosition({
                positionId: positionId,
                vault: msg.sender,
                auction: auction,
                token: token,
                tokenAmount: tokenAmount,
                currencyAmount: msg.value,
                sqrtPriceX96: sqrtPriceX96,
                tickLower: tickLower,
                tickUpper: tickUpper,
                timestamp: block.timestamp
            })
        );

        emit UniswapV4LiquiditySeeded(
            positionId,
            msg.sender,
            auction,
            token,
            tokenAmount,
            msg.value,
            sqrtPriceX96,
            tickLower,
            tickUpper
        );
    }

    function positionCount() external view returns (uint256) {
        return positions.length;
    }
}
