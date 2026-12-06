// SPDX-License-Identifier: MIT
pragma solidity 0.8.35;

import {Script, console2} from "forge-std/Script.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

// Bloxchain
import {BasicAccount} from "@bloxchain/account/BasicAccount.sol";
import {BasicFactory} from "@bloxchain/factory/BasicFactory.sol";
import {EngineBlox} from "@bloxchain/core/lib/EngineBlox.sol";
import {GuardControllerDefinitions} from "@bloxchain/core/execution/lib/definitions/GuardControllerDefinitions.sol";
import {IGuardController} from "@bloxchain/core/execution/interface/IGuardController.sol";
import {RuntimeRBACDefinitions} from "@bloxchain/core/access/lib/definitions/RuntimeRBACDefinitions.sol";
import {IRuntimeRBAC} from "@bloxchain/core/access/interface/IRuntimeRBAC.sol";

// ENSv2
import {PermissionedResolver} from "@ens-v2/resolver/PermissionedResolver.sol";
import {PermissionedRegistry} from "@ens-v2/registry/PermissionedRegistry.sol";
import {IRegistry} from "@ens-v2/registry/interfaces/IRegistry.sol";
import {EACBaseRolesLib} from "@ens-v2/access-control/libraries/EACBaseRolesLib.sol";
import {LabelStore} from "@ens-v2/utils/LabelStore.sol";
import {IContractNamer} from "@ens-v2/reverse-registrar/interfaces/IContractNamer.sol";
import {VerifiableFactory} from "@ensdomains/verifiable-factory/VerifiableFactory.sol";
import {NameCoder} from "@ens/contracts/utils/NameCoder.sol";
import {COIN_TYPE_ETH} from "@ens/contracts/utils/ENSIP19.sol";

// ERC-8004
import {HardhatMinimalUUPS} from "@erc8004/HardhatMinimalUUPS.sol";
import {IdentityRegistryUpgradeable} from "@erc8004/IdentityRegistryUpgradeable.sol";
import {ERC1967Proxy} from "@erc8004/ERC1967Proxy.sol";

// PolicyBid
import {PolicyBidERC7930} from "../src/PolicyBidERC7930.sol";
import {PolicyBidPolicyGuard} from "../src/PolicyBidPolicyGuard.sol";
import {PolicyBidLiquidityAdapter} from "../src/PolicyBidLiquidityAdapter.sol";
import {MockAuctionToken} from "../src/mocks/MockAuctionToken.sol";
import {MockV4PoolManager} from "../src/mocks/MockV4PoolManager.sol";

struct CCAAuctionParameters {
    address currency;
    address tokensRecipient;
    address fundsRecipient;
    uint64 startBlock;
    uint64 endBlock;
    uint64 claimBlock;
    uint256 tickSpacing;
    address validationHook;
    uint256 floorPrice;
    uint128 requiredCurrencyRaised;
    bytes auctionStepsData;
}

interface ICCAFactory {
    function create(address token, uint256 amount, bytes calldata configData, bytes32 salt)
        external
        returns (address);
}

interface ICCA {
    function onTokensReceived() external;
    function claimTokensBatch(address owner, uint256[] calldata bidIds) external;
    function exitBid(uint256 bidId) external;
}

/// @title DeployPolicyBid
/// @notice Deploys the complete PolicyBid stack (Bloxchain, Uniswap CCA v2.1.0, ENSv2, ERC-8004, PolicyGuard, V4 Adapter)
///         onto a local Anvil node or testnet and writes `../deployments/local.json`.
contract DeployPolicyBid is Script {
    // Standard Anvil deterministic keys (accounts #0..#4)
    uint256 constant OWNER_PK = 0xac0974bec39a17e36ba4a6b4d238ff944bacb478cbed5efcae784d7bf4f2ff80;
    uint256 constant BROADCASTER_PK = 0x59c6995e998f97a5a0044966f0945389dc9e86dae88c7a8412f4603b6b78690d;
    uint256 constant RECOVERY_PK = 0x5de4111afa1a4b94908f83103eb1f1706367c2e68ca870fc3fb9a804cdab365a;
    uint256 constant ALPHA_HOT_PK = 0x7c852118294e51e653712a81e05800f419141751be58f605c371e15141b007a6;
    uint256 constant BETA_HOT_PK = 0x47e179ec197488593b187f80a00eb0da91f1b9d0b13f8733639f19c30a34926a;

    uint256 constant TICK_SPACING = 1 << 80;
    uint256 constant FLOOR_PRICE = 1 << 86;
    uint256 constant MAX_BID_PRICE_POLICY = 1 << 88;
    uint128 constant MAX_BID_AMOUNT = 3 ether;
    uint128 constant MAX_TOTAL_POSITION = 5 ether;
    uint128 constant AUCTION_SUPPLY = 1_000_000 ether;
    bytes32 constant BIDDER_AGENT_ROLE = keccak256("BIDDER_AGENT_ROLE");

    function run() external {
        address treasuryOwner = vm.addr(OWNER_PK);
        address broadcaster = vm.addr(BROADCASTER_PK);
        address recovery = vm.addr(RECOVERY_PK);
        address alphaHotKey = vm.addr(ALPHA_HOT_PK);
        address betaHotKey = vm.addr(BETA_HOT_PK);

        vm.startBroadcast(OWNER_PK);

        // 1. Bloxchain BasicAccount + BasicFactory + clone vault (1 day timelock)
        BasicAccount basicAccountImpl = new BasicAccount();
        BasicFactory basicFactory = new BasicFactory(address(basicAccountImpl));
        BasicAccount vault = BasicAccount(payable(basicFactory.cloneBlox(treasuryOwner, broadcaster, recovery, 1 days)));
        (bool funded,) = payable(address(vault)).call{value: 20 ether}("");
        require(funded, "vault funding failed");

        // 2. PolicyGuard + V4 PoolManager + LiquidityAdapter
        PolicyBidPolicyGuard policyGuard = new PolicyBidPolicyGuard();
        MockV4PoolManager v4PoolManager = new MockV4PoolManager();
        PolicyBidLiquidityAdapter liquidityAdapter = new PolicyBidLiquidityAdapter(address(v4PoolManager));

        // 3. Uniswap CCA v2.1.0 Factory + Auction + CCALens
        MockAuctionToken auctionToken = new MockAuctionToken("PolicyBid Governance Token", "PBID", AUCTION_SUPPLY, treasuryOwner);
        address ccaFactoryAddr = deployCode(
            "../vendor/cca/out/ContinuousClearingAuctionFactory.sol/ContinuousClearingAuctionFactory.json",
            abi.encode(address(0))
        );
        address ccaLensAddr = deployCode("../vendor/cca/out/CCALens.sol/CCALens.json");

        uint64 startBlock = uint64(block.number + 2);
        uint64 endBlock = startBlock + 30;
        uint64 claimBlock = endBlock + 1;
        // 30 blocks * 333_333 = 9_999_990 -> split into 2 steps summing to 10_000_000:
        // 20 blocks * 300_000 (6_000_000) + 10 blocks * 400_000 (4_000_000) = 10_000_000
        bytes memory stepsData = abi.encodePacked(uint24(300_000), uint40(20), uint24(400_000), uint40(10));

        CCAAuctionParameters memory params = CCAAuctionParameters({
            currency: address(0),
            tokensRecipient: treasuryOwner,
            fundsRecipient: treasuryOwner,
            startBlock: startBlock,
            endBlock: endBlock,
            claimBlock: claimBlock,
            tickSpacing: TICK_SPACING,
            validationHook: address(0),
            floorPrice: FLOOR_PRICE,
            requiredCurrencyRaised: 1 ether,
            auctionStepsData: stepsData
        });

        address auctionAddr = ICCAFactory(ccaFactoryAddr).create(
            address(auctionToken), AUCTION_SUPPLY, abi.encode(params), bytes32(uint256(42))
        );
        auctionToken.transfer(auctionAddr, AUCTION_SUPPLY);
        ICCA(auctionAddr).onTokensReceived();

        // 4. Configure PolicyGuard
        policyGuard.configurePolicy(address(vault), MAX_BID_AMOUNT, MAX_TOTAL_POSITION, MAX_BID_PRICE_POLICY, true);
        policyGuard.setPermittedAuction(address(vault), auctionAddr, true);

        // 5. ENSv2 + ERC-8004 + Turnstile Key-Split
        LabelStore labelStore = new LabelStore(IContractNamer(address(0)));
        PermissionedRegistry rootRegistry = new PermissionedRegistry(labelStore, treasuryOwner, EACBaseRolesLib.ALL_ROLES);
        PermissionedRegistry ethRegistry = new PermissionedRegistry(labelStore, treasuryOwner, EACBaseRolesLib.ALL_ROLES);
        PermissionedRegistry fleetSubregistry = new PermissionedRegistry(labelStore, treasuryOwner, EACBaseRolesLib.ALL_ROLES);

        VerifiableFactory ensFactory = new VerifiableFactory();
        PermissionedResolver resolverImpl = new PermissionedResolver(treasuryOwner);
        bytes memory initData =
            abi.encodeCall(PermissionedResolver.initialize, (treasuryOwner, EACBaseRolesLib.ALL_ROLES, new bytes[](0)));
        PermissionedResolver resolver = PermissionedResolver(
            ensFactory.deployProxy(address(resolverImpl), uint256(keccak256(initData)), initData)
        );

        uint64 expiry = uint64(block.timestamp + 365 days);
        rootRegistry.register("eth", treasuryOwner, ethRegistry, address(resolver), EACBaseRolesLib.ALL_ROLES, expiry);
        ethRegistry.register(
            "policybid", treasuryOwner, fleetSubregistry, address(resolver), EACBaseRolesLib.ALL_ROLES, expiry
        );
        fleetSubregistry.register(
            "alpha", treasuryOwner, IRegistry(address(0)), address(resolver), EACBaseRolesLib.ALL_ROLES, expiry
        );
        fleetSubregistry.register(
            "beta", treasuryOwner, IRegistry(address(0)), address(resolver), EACBaseRolesLib.ALL_ROLES, expiry
        );

        // ERC-8004 IdentityRegistryUpgradeable
        HardhatMinimalUUPS minimalImpl = new HardhatMinimalUUPS();
        ERC1967Proxy idProxy =
            new ERC1967Proxy(address(minimalImpl), abi.encodeCall(HardhatMinimalUUPS.initialize, (address(0))));
        IdentityRegistryUpgradeable idImpl = new IdentityRegistryUpgradeable();
        HardhatMinimalUUPS(address(idProxy)).upgradeToAndCall(
            address(idImpl), abi.encodeCall(IdentityRegistryUpgradeable.initialize, ())
        );
        IdentityRegistryUpgradeable identityRegistry = IdentityRegistryUpgradeable(address(idProxy));

        uint256 alphaAgentId = identityRegistry.register("http://localhost:3001/agents/alpha.json");
        identityRegistry.setMetadata(alphaAgentId, "ensName", bytes("alpha.policybid.eth"));
        uint256 betaAgentId = identityRegistry.register("http://localhost:3001/agents/beta.json");
        identityRegistry.setMetadata(betaAgentId, "ensName", bytes("beta.policybid.eth"));

        bytes memory alphaDns = NameCoder.encode("alpha.policybid.eth");
        bytes32 alphaNode = NameCoder.namehash(alphaDns, 0);
        bytes memory betaDns = NameCoder.encode("beta.policybid.eth");
        bytes32 betaNode = NameCoder.namehash(betaDns, 0);

        resolver.setText(
            alphaNode, PolicyBidERC7930.ensip25TextKey(block.chainid, address(identityRegistry), alphaAgentId), "1"
        );
        resolver.setText(
            betaNode, PolicyBidERC7930.ensip25TextKey(block.chainid, address(identityRegistry), betaAgentId), "1"
        );

        resolver.setText(
            alphaNode,
            "agent-context",
            "PolicyBid Alpha CCA Bidding Agent. Governed by Bloxchain BasicAccount; maxBid=3 ETH, totalCap=5 ETH."
        );
        resolver.setText(alphaNode, "agent-endpoint[mcp]", "http://localhost:3001/mcp");
        resolver.setText(
            betaNode,
            "agent-context",
            "PolicyBid Beta CCA Liquidity Agent. Governed by Bloxchain BasicAccount; staged v4 LP via 1-90d timelock."
        );
        resolver.setText(betaNode, "agent-endpoint[mcp]", "http://localhost:3001/mcp");

        string memory ensip28Key = PolicyBidERC7930.ensip28DataKey(block.chainid, 0);
        resolver.setData(alphaNode, ensip28Key, abi.encodePacked(address(vault)));
        resolver.setData(betaNode, ensip28Key, abi.encodePacked(address(vault)));
        resolver.setAddr(alphaNode, COIN_TYPE_ETH, abi.encodePacked(address(vault)));
        resolver.setAddr(betaNode, COIN_TYPE_ETH, abi.encodePacked(address(vault)));

        // Turnstile key-split: hot keys ONLY get strategy.status & bid.quote text roles
        resolver.authorizeTextRoles(alphaDns, "strategy.status", alphaHotKey, true);
        resolver.authorizeTextRoles(alphaDns, "bid.quote", alphaHotKey, true);
        resolver.authorizeTextRoles(betaDns, "strategy.status", betaHotKey, true);
        resolver.authorizeTextRoles(betaDns, "bid.quote", betaHotKey, true);

        vm.stopBroadcast();

        // 6. Broadcaster submits signed Guard & RBAC config batches to BasicAccount
        _configureVaultViaBroadcaster(vault, policyGuard, auctionAddr, liquidityAdapter, address(auctionToken), treasuryOwner, broadcaster, alphaHotKey, betaHotKey);

        // 7. Write deployment manifest for TypeScript agent and Next.js dashboard
        string memory jsonKey = "deploy";
        vm.serializeAddress(jsonKey, "basicAccountImpl", address(basicAccountImpl));
        vm.serializeAddress(jsonKey, "basicFactory", address(basicFactory));
        vm.serializeAddress(jsonKey, "vault", address(vault));
        vm.serializeAddress(jsonKey, "policyGuard", address(policyGuard));
        vm.serializeAddress(jsonKey, "v4PoolManager", address(v4PoolManager));
        vm.serializeAddress(jsonKey, "liquidityAdapter", address(liquidityAdapter));
        vm.serializeAddress(jsonKey, "auctionToken", address(auctionToken));
        vm.serializeAddress(jsonKey, "ccaFactory", ccaFactoryAddr);
        vm.serializeAddress(jsonKey, "ccaLens", ccaLensAddr);
        vm.serializeAddress(jsonKey, "auction", auctionAddr);
        vm.serializeAddress(jsonKey, "rootRegistry", address(rootRegistry));
        vm.serializeAddress(jsonKey, "ethRegistry", address(ethRegistry));
        vm.serializeAddress(jsonKey, "fleetSubregistry", address(fleetSubregistry));
        vm.serializeAddress(jsonKey, "resolver", address(resolver));
        vm.serializeAddress(jsonKey, "identityRegistry", address(identityRegistry));
        vm.serializeUint(jsonKey, "chainId", block.chainid);
        vm.serializeUint(jsonKey, "startBlock", startBlock);
        vm.serializeUint(jsonKey, "endBlock", endBlock);
        vm.serializeUint(jsonKey, "claimBlock", claimBlock);
        vm.serializeUint(jsonKey, "floorPriceQ96", FLOOR_PRICE);
        vm.serializeUint(jsonKey, "tickSpacingQ96", TICK_SPACING);
        vm.serializeUint(jsonKey, "maxBidPriceQ96", MAX_BID_PRICE_POLICY);
        vm.serializeUint(jsonKey, "maxBidAmountWei", MAX_BID_AMOUNT);
        vm.serializeUint(jsonKey, "maxTotalPositionWei", MAX_TOTAL_POSITION);
        vm.serializeBytes32(jsonKey, "alphaNode", alphaNode);
        vm.serializeBytes32(jsonKey, "betaNode", betaNode);
        vm.serializeString(jsonKey, "ensip28Key", ensip28Key);
        string memory finalJson = vm.serializeAddress(jsonKey, "treasuryOwner", treasuryOwner);
        vm.writeJson(finalJson, "../deployments/local.json");

        console2.log("PolicyBid deployed. Vault:", address(vault));
        console2.log("Auction:", auctionAddr);
        console2.log("Resolver:", address(resolver));
    }

    function _configureVaultViaBroadcaster(
        BasicAccount vault,
        PolicyBidPolicyGuard policyGuard,
        address auctionAddr,
        PolicyBidLiquidityAdapter liquidityAdapter,
        address tokenAddr,
        address treasuryOwner,
        address broadcaster,
        address alphaHotKey,
        address betaHotKey
    ) internal {
        bytes4 submitGuardedBidSel = PolicyBidPolicyGuard.submitGuardedBid.selector;
        bytes4 claimTokensBatchSel = ICCA.claimTokensBatch.selector;
        bytes4 exitBidSel = ICCA.exitBid.selector;
        bytes4 seedLiquiditySel = PolicyBidLiquidityAdapter.seedLiquidity.selector;
        bytes4 erc20ApproveSel = IERC20.approve.selector;

        EngineBlox.TxAction[] memory metaActions = new EngineBlox.TxAction[](2);
        metaActions[0] = EngineBlox.TxAction.SIGN_META_REQUEST_AND_APPROVE;
        metaActions[1] = EngineBlox.TxAction.EXECUTE_META_REQUEST_AND_APPROVE;

        EngineBlox.TxAction[] memory timelockActions = new EngineBlox.TxAction[](3);
        timelockActions[0] = EngineBlox.TxAction.EXECUTE_TIME_DELAY_REQUEST;
        timelockActions[1] = EngineBlox.TxAction.EXECUTE_TIME_DELAY_APPROVE;
        timelockActions[2] = EngineBlox.TxAction.EXECUTE_TIME_DELAY_CANCEL;

        IGuardController.GuardConfigAction[] memory guardActions = new IGuardController.GuardConfigAction[](10);
        guardActions[0] = IGuardController.GuardConfigAction(
            IGuardController.GuardConfigActionType.REGISTER_FUNCTION,
            GuardControllerDefinitions.encodeRegisterFunction(
                "submitGuardedBid(address,uint256,uint128,address,uint256,bytes)",
                "CCA_GUARDED_BID",
                metaActions
            )
        );
        guardActions[1] = IGuardController.GuardConfigAction(
            IGuardController.GuardConfigActionType.ADD_TARGET_TO_WHITELIST,
            GuardControllerDefinitions.encodeAddTargetToWhitelist(submitGuardedBidSel, address(policyGuard))
        );
        guardActions[2] = IGuardController.GuardConfigAction(
            IGuardController.GuardConfigActionType.REGISTER_FUNCTION,
            GuardControllerDefinitions.encodeRegisterFunction(
                "claimTokensBatch(address,uint256[])",
                "CCA_CLAIM_BATCH",
                metaActions
            )
        );
        guardActions[3] = IGuardController.GuardConfigAction(
            IGuardController.GuardConfigActionType.ADD_TARGET_TO_WHITELIST,
            GuardControllerDefinitions.encodeAddTargetToWhitelist(claimTokensBatchSel, auctionAddr)
        );
        guardActions[4] = IGuardController.GuardConfigAction(
            IGuardController.GuardConfigActionType.REGISTER_FUNCTION,
            GuardControllerDefinitions.encodeRegisterFunction(
                "exitBid(uint256)",
                "CCA_EXIT_BID",
                metaActions
            )
        );
        guardActions[5] = IGuardController.GuardConfigAction(
            IGuardController.GuardConfigActionType.ADD_TARGET_TO_WHITELIST,
            GuardControllerDefinitions.encodeAddTargetToWhitelist(exitBidSel, auctionAddr)
        );
        guardActions[6] = IGuardController.GuardConfigAction(
            IGuardController.GuardConfigActionType.REGISTER_FUNCTION,
            GuardControllerDefinitions.encodeRegisterFunction(
                "seedLiquidity(address,address,uint256,uint160,int24,int24)",
                "V4_SEED_LIQUIDITY",
                timelockActions
            )
        );
        guardActions[7] = IGuardController.GuardConfigAction(
            IGuardController.GuardConfigActionType.ADD_TARGET_TO_WHITELIST,
            GuardControllerDefinitions.encodeAddTargetToWhitelist(seedLiquiditySel, address(liquidityAdapter))
        );
        guardActions[8] = IGuardController.GuardConfigAction(
            IGuardController.GuardConfigActionType.REGISTER_FUNCTION,
            GuardControllerDefinitions.encodeRegisterFunction(
                "approve(address,uint256)",
                "ERC20_APPROVE",
                timelockActions
            )
        );
        guardActions[9] = IGuardController.GuardConfigAction(
            IGuardController.GuardConfigActionType.ADD_TARGET_TO_WHITELIST,
            GuardControllerDefinitions.encodeAddTargetToWhitelist(erc20ApproveSel, tokenAddr)
        );

        EngineBlox.MetaTxParams memory guardMetaParams = vault.createMetaTxParams(
            address(vault),
            GuardControllerDefinitions.GUARD_CONFIG_BATCH_META_SELECTOR,
            EngineBlox.TxAction.SIGN_META_REQUEST_AND_APPROVE,
            1 hours,
            type(uint256).max,
            treasuryOwner
        );
        EngineBlox.MetaTransaction memory guardMetaTx = vault.generateUnsignedMetaTransactionForNew(
            treasuryOwner,
            address(vault),
            0,
            0,
            GuardControllerDefinitions.CONTROLLER_CONFIG_BATCH,
            GuardControllerDefinitions.GUARD_CONFIG_BATCH_EXECUTE_SELECTOR,
            GuardControllerDefinitions.guardConfigBatchExecutionParams(guardActions),
            guardMetaParams
        );
        (uint8 gv, bytes32 gr, bytes32 gs) = vm.sign(OWNER_PK, guardMetaTx.message);
        guardMetaTx.signature = abi.encodePacked(gr, gs, gv);

        vm.broadcast(BROADCASTER_PK);
        vault.guardConfigBatchRequestAndApprove(guardMetaTx);

        EngineBlox.TxAction[] memory signOnly = new EngineBlox.TxAction[](1);
        signOnly[0] = EngineBlox.TxAction.SIGN_META_REQUEST_AND_APPROVE;
        EngineBlox.TxAction[] memory execOnly = new EngineBlox.TxAction[](1);
        execOnly[0] = EngineBlox.TxAction.EXECUTE_META_REQUEST_AND_APPROVE;

        IRuntimeRBAC.RoleConfigAction[] memory roleActions = new IRuntimeRBAC.RoleConfigAction[](12);
        roleActions[0] = IRuntimeRBAC.RoleConfigAction(
            IRuntimeRBAC.RoleConfigActionType.CREATE_ROLE,
            RuntimeRBACDefinitions.encodeCreateRole("BIDDER_AGENT_ROLE", 8)
        );
        roleActions[1] = IRuntimeRBAC.RoleConfigAction(
            IRuntimeRBAC.RoleConfigActionType.ADD_WALLET,
            RuntimeRBACDefinitions.encodeAddWallet(BIDDER_AGENT_ROLE, alphaHotKey)
        );
        roleActions[2] = IRuntimeRBAC.RoleConfigAction(
            IRuntimeRBAC.RoleConfigActionType.ADD_WALLET,
            RuntimeRBACDefinitions.encodeAddWallet(BIDDER_AGENT_ROLE, betaHotKey)
        );

        bytes4[] memory hReqApp = new bytes4[](1);
        hReqApp[0] = GuardControllerDefinitions.REQUEST_AND_APPROVE_EXECUTION_SELECTOR;
        roleActions[3] = IRuntimeRBAC.RoleConfigAction(
            IRuntimeRBAC.RoleConfigActionType.ADD_FUNCTION_TO_ROLE,
            RuntimeRBACDefinitions.encodeAddFunctionToRole(
                BIDDER_AGENT_ROLE,
                EngineBlox.FunctionPermission(
                    GuardControllerDefinitions.REQUEST_AND_APPROVE_EXECUTION_SELECTOR,
                    EngineBlox.createBitmapFromActions(signOnly),
                    hReqApp
                )
            )
        );
        bytes4[] memory hBid = new bytes4[](1);
        hBid[0] = submitGuardedBidSel;
        roleActions[4] = IRuntimeRBAC.RoleConfigAction(
            IRuntimeRBAC.RoleConfigActionType.ADD_FUNCTION_TO_ROLE,
            RuntimeRBACDefinitions.encodeAddFunctionToRole(
                BIDDER_AGENT_ROLE,
                EngineBlox.FunctionPermission(submitGuardedBidSel, EngineBlox.createBitmapFromActions(signOnly), hBid)
            )
        );
        bytes4[] memory hClaim = new bytes4[](1);
        hClaim[0] = claimTokensBatchSel;
        roleActions[5] = IRuntimeRBAC.RoleConfigAction(
            IRuntimeRBAC.RoleConfigActionType.ADD_FUNCTION_TO_ROLE,
            RuntimeRBACDefinitions.encodeAddFunctionToRole(
                BIDDER_AGENT_ROLE,
                EngineBlox.FunctionPermission(claimTokensBatchSel, EngineBlox.createBitmapFromActions(signOnly), hClaim)
            )
        );
        bytes4[] memory hExit = new bytes4[](1);
        hExit[0] = exitBidSel;
        roleActions[6] = IRuntimeRBAC.RoleConfigAction(
            IRuntimeRBAC.RoleConfigActionType.ADD_FUNCTION_TO_ROLE,
            RuntimeRBACDefinitions.encodeAddFunctionToRole(
                BIDDER_AGENT_ROLE,
                EngineBlox.FunctionPermission(exitBidSel, EngineBlox.createBitmapFromActions(signOnly), hExit)
            )
        );
        roleActions[7] = IRuntimeRBAC.RoleConfigAction(
            IRuntimeRBAC.RoleConfigActionType.ADD_FUNCTION_TO_ROLE,
            RuntimeRBACDefinitions.encodeAddFunctionToRole(
                EngineBlox.BROADCASTER_ROLE,
                EngineBlox.FunctionPermission(submitGuardedBidSel, EngineBlox.createBitmapFromActions(execOnly), hBid)
            )
        );
        roleActions[8] = IRuntimeRBAC.RoleConfigAction(
            IRuntimeRBAC.RoleConfigActionType.ADD_FUNCTION_TO_ROLE,
            RuntimeRBACDefinitions.encodeAddFunctionToRole(
                EngineBlox.BROADCASTER_ROLE,
                EngineBlox.FunctionPermission(claimTokensBatchSel, EngineBlox.createBitmapFromActions(execOnly), hClaim)
            )
        );
        roleActions[9] = IRuntimeRBAC.RoleConfigAction(
            IRuntimeRBAC.RoleConfigActionType.ADD_FUNCTION_TO_ROLE,
            RuntimeRBACDefinitions.encodeAddFunctionToRole(
                EngineBlox.BROADCASTER_ROLE,
                EngineBlox.FunctionPermission(exitBidSel, EngineBlox.createBitmapFromActions(execOnly), hExit)
            )
        );
        bytes4[] memory hSeed = new bytes4[](1);
        hSeed[0] = seedLiquiditySel;
        roleActions[10] = IRuntimeRBAC.RoleConfigAction(
            IRuntimeRBAC.RoleConfigActionType.ADD_FUNCTION_TO_ROLE,
            RuntimeRBACDefinitions.encodeAddFunctionToRole(
                EngineBlox.OWNER_ROLE,
                EngineBlox.FunctionPermission(
                    seedLiquiditySel,
                    EngineBlox.createBitmapFromActions(timelockActions),
                    hSeed
                )
            )
        );
        bytes4[] memory hApprove = new bytes4[](1);
        hApprove[0] = erc20ApproveSel;
        roleActions[11] = IRuntimeRBAC.RoleConfigAction(
            IRuntimeRBAC.RoleConfigActionType.ADD_FUNCTION_TO_ROLE,
            RuntimeRBACDefinitions.encodeAddFunctionToRole(
                EngineBlox.OWNER_ROLE,
                EngineBlox.FunctionPermission(
                    erc20ApproveSel,
                    EngineBlox.createBitmapFromActions(timelockActions),
                    hApprove
                )
            )
        );

        EngineBlox.MetaTxParams memory roleMetaParams = vault.createMetaTxParams(
            address(vault),
            RuntimeRBACDefinitions.ROLE_CONFIG_BATCH_META_SELECTOR,
            EngineBlox.TxAction.SIGN_META_REQUEST_AND_APPROVE,
            1 hours,
            type(uint256).max,
            treasuryOwner
        );
        EngineBlox.MetaTransaction memory roleMetaTx = vault.generateUnsignedMetaTransactionForNew(
            treasuryOwner,
            address(vault),
            0,
            0,
            RuntimeRBACDefinitions.ROLE_CONFIG_BATCH,
            RuntimeRBACDefinitions.ROLE_CONFIG_BATCH_EXECUTE_SELECTOR,
            RuntimeRBACDefinitions.roleConfigBatchExecutionParams(roleActions),
            roleMetaParams
        );
        (uint8 rv, bytes32 rr, bytes32 rs) = vm.sign(OWNER_PK, roleMetaTx.message);
        roleMetaTx.signature = abi.encodePacked(rr, rs, rv);

        vm.broadcast(BROADCASTER_PK);
        vault.roleConfigBatchRequestAndApprove(roleMetaTx);
    }
}
