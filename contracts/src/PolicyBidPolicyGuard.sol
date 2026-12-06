// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

interface IOwnableVault {
    function owner() external view returns (address);
}

interface ICCAAuctionMinimal {
    function submitBid(
        uint256 maxPriceQ96,
        uint128 amount,
        address owner,
        uint256 prevTickPriceQ96,
        bytes calldata hookData
    ) external payable returns (uint256 bidId);
}

/// @title PolicyBidPolicyGuard
/// @notice On-chain treasury bidding policy enforcer paired with a Bloxchain BasicAccount.
/// @dev GuardController whitelists this contract as the sole execution target for `submitGuardedBid`.
///      Enforces hard position limits, per-bid caps, max Q96 bid price, permitted CCA targets,
///      and vault-bound ownership so autonomous agents cannot trap or redirect treasury funds.
contract PolicyBidPolicyGuard {
    struct VaultPolicy {
        bool configured;
        bool active;
        uint128 maxBidAmount;
        uint128 maxTotalPosition;
        uint256 maxBidPriceQ96;
        uint256 totalSpent;
    }

    error UnauthorizedPolicyConfig(address caller, address vault);
    error PolicyNotActive(address vault);
    error AuctionNotPermitted(address vault, address auction);
    error InvalidBidRecipient(address providedOwner, address requiredVault);
    error InvalidBidValue(uint256 msgValue, uint128 amount);
    error PolicyBidAmountExceeded(uint128 requested, uint128 maxAllowed);
    error PolicyPositionLimitExceeded(uint256 projectedTotal, uint128 maxTotalPosition);
    error PolicyMaxBidPriceExceeded(uint256 requestedPriceQ96, uint256 maxBidPriceQ96);

    event VaultPolicyConfigured(
        address indexed vault,
        uint128 maxBidAmount,
        uint128 maxTotalPosition,
        uint256 maxBidPriceQ96,
        bool active
    );
    event AuctionPermitUpdated(address indexed vault, address indexed auction, bool permitted);
    event GuardedBidExecuted(
        address indexed vault,
        address indexed auction,
        uint256 indexed bidId,
        uint256 maxPriceQ96,
        uint128 amount,
        uint256 cumulativeSpent
    );

    mapping(address vault => VaultPolicy) public vaultPolicies;
    mapping(address vault => mapping(address auction => bool)) public permittedAuctions;
    mapping(address vault => mapping(address auction => uint256[])) private _vaultBidIds;

    modifier onlyVaultOrOwner(address vault) {
        if (msg.sender != vault && msg.sender != IOwnableVault(vault).owner()) {
            revert UnauthorizedPolicyConfig(msg.sender, vault);
        }
        _;
    }

    /// @notice Configures hard treasury limits for a Bloxchain BasicAccount vault.
    function configurePolicy(
        address vault,
        uint128 maxBidAmount,
        uint128 maxTotalPosition,
        uint256 maxBidPriceQ96,
        bool active
    ) external onlyVaultOrOwner(vault) {
        VaultPolicy storage policy = vaultPolicies[vault];
        policy.configured = true;
        policy.active = active;
        policy.maxBidAmount = maxBidAmount;
        policy.maxTotalPosition = maxTotalPosition;
        policy.maxBidPriceQ96 = maxBidPriceQ96;

        emit VaultPolicyConfigured(vault, maxBidAmount, maxTotalPosition, maxBidPriceQ96, active);
    }

    /// @notice Adds or removes a permitted Uniswap CCA target contract for `vault`.
    function setPermittedAuction(address vault, address auction, bool permitted) external onlyVaultOrOwner(vault) {
        permittedAuctions[vault][auction] = permitted;
        emit AuctionPermitUpdated(vault, auction, permitted);
    }

    /// @notice Executes a policy-checked bid on a permitted Uniswap CCA auction on behalf of `msg.sender` (the BasicAccount vault).
    function submitGuardedBid(
        address auction,
        uint256 maxPriceQ96,
        uint128 amount,
        address owner,
        uint256 prevTickPriceQ96,
        bytes calldata hookData
    ) external payable returns (uint256 bidId) {
        address vault = msg.sender;
        VaultPolicy storage policy = vaultPolicies[vault];

        if (!policy.configured || !policy.active) {
            revert PolicyNotActive(vault);
        }
        if (!permittedAuctions[vault][auction]) {
            revert AuctionNotPermitted(vault, auction);
        }
        if (owner != vault) {
            revert InvalidBidRecipient(owner, vault);
        }
        if (amount == 0 || msg.value != amount) {
            revert InvalidBidValue(msg.value, amount);
        }
        if (amount > policy.maxBidAmount) {
            revert PolicyBidAmountExceeded(amount, policy.maxBidAmount);
        }
        uint256 projected = policy.totalSpent + amount;
        if (projected > policy.maxTotalPosition) {
            revert PolicyPositionLimitExceeded(projected, policy.maxTotalPosition);
        }
        if (maxPriceQ96 > policy.maxBidPriceQ96) {
            revert PolicyMaxBidPriceExceeded(maxPriceQ96, policy.maxBidPriceQ96);
        }

        policy.totalSpent = projected;

        bidId = ICCAAuctionMinimal(auction).submitBid{value: amount}(
            maxPriceQ96,
            amount,
            vault,
            prevTickPriceQ96,
            hookData
        );

        _vaultBidIds[vault][auction].push(bidId);
        emit GuardedBidExecuted(vault, auction, bidId, maxPriceQ96, amount, projected);
    }

    /// @notice Implements Uniswap CCA `IValidationHook.validate` as an extra defense-in-depth layer.
    function validate(
        uint256 maxPrice,
        uint128 amount,
        address owner,
        address sender,
        bytes calldata
    ) external view {
        // When invoked via PolicyBidPolicyGuard.submitGuardedBid, sender == address(this) and owner == vault.
        // If invoked directly against an auction wired to this hook, enforce policy against `owner` when configured.
        address vault = owner;
        VaultPolicy storage policy = vaultPolicies[vault];
        if (!policy.configured || !policy.active) {
            revert PolicyNotActive(vault);
        }
        if (!permittedAuctions[vault][msg.sender]) {
            revert AuctionNotPermitted(vault, msg.sender);
        }
        if (sender != address(this) && sender != vault) {
            revert InvalidBidRecipient(sender, vault);
        }
        if (amount > policy.maxBidAmount) {
            revert PolicyBidAmountExceeded(amount, policy.maxBidAmount);
        }
        if (maxPrice > policy.maxBidPriceQ96) {
            revert PolicyMaxBidPriceExceeded(maxPrice, policy.maxBidPriceQ96);
        }
    }

    /// @notice Pre-flight view helper for agents and UI to inspect whether a bid complies with on-chain policy.
    function checkBidPolicy(
        address vault,
        address auction,
        uint256 maxPriceQ96,
        uint128 amount,
        address owner
    ) external view returns (bool allowed, string memory reason) {
        VaultPolicy storage policy = vaultPolicies[vault];
        if (!policy.configured || !policy.active) return (false, "PolicyNotActive");
        if (!permittedAuctions[vault][auction]) return (false, "AuctionNotPermitted");
        if (owner != vault) return (false, "InvalidBidRecipient");
        if (amount == 0) return (false, "ZeroBidAmount");
        if (amount > policy.maxBidAmount) return (false, "PolicyBidAmountExceeded");
        if (policy.totalSpent + amount > policy.maxTotalPosition) return (false, "PolicyPositionLimitExceeded");
        if (maxPriceQ96 > policy.maxBidPriceQ96) return (false, "PolicyMaxBidPriceExceeded");
        return (true, "OK");
    }

    function getVaultBidIds(address vault, address auction) external view returns (uint256[] memory) {
        return _vaultBidIds[vault][auction];
    }

    function remainingBudget(address vault) external view returns (uint256) {
        VaultPolicy storage policy = vaultPolicies[vault];
        if (policy.totalSpent >= policy.maxTotalPosition) return 0;
        return policy.maxTotalPosition - policy.totalSpent;
    }
}
