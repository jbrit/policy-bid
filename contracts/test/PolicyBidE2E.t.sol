// SPDX-License-Identifier: MIT
pragma solidity 0.8.35;

import {Test, console2} from "forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {ERC1155Holder} from "@openzeppelin/contracts/token/ERC1155/utils/ERC1155Holder.sol";

// Bloxchain Protocol
import {BasicAccount} from "@bloxchain/account/BasicAccount.sol";
import {BasicFactory} from "@bloxchain/factory/BasicFactory.sol";
import {EngineBlox} from "@bloxchain/core/lib/EngineBlox.sol";
import {SharedValidation} from "@bloxchain/core/lib/utils/SharedValidation.sol";
import {GuardControllerDefinitions} from "@bloxchain/core/execution/lib/definitions/GuardControllerDefinitions.sol";
import {IGuardController} from "@bloxchain/core/execution/interface/IGuardController.sol";
import {RuntimeRBACDefinitions} from "@bloxchain/core/access/lib/definitions/RuntimeRBACDefinitions.sol";
import {IRuntimeRBAC} from "@bloxchain/core/access/interface/IRuntimeRBAC.sol";

// ENSv2
import {PermissionedResolver} from "@ens-v2/resolver/PermissionedResolver.sol";
import {PermissionedResolverLib} from "@ens-v2/resolver/libraries/PermissionedResolverLib.sol";
import {PermissionedRegistry} from "@ens-v2/registry/PermissionedRegistry.sol";
import {IRegistry} from "@ens-v2/registry/interfaces/IRegistry.sol";
import {IEnhancedAccessControl} from "@ens-v2/access-control/interfaces/IEnhancedAccessControl.sol";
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

// PolicyBid contracts
import {PolicyBidERC7930} from "../src/PolicyBidERC7930.sol";
import {PolicyBidPolicyGuard} from "../src/PolicyBidPolicyGuard.sol";
import {PolicyBidLiquidityAdapter} from "../src/PolicyBidLiquidityAdapter.sol";
import {MockAuctionToken} from "../src/mocks/MockAuctionToken.sol";
import {MockV4PoolManager} from "../src/mocks/MockV4PoolManager.sol";

// Minimal interfaces matching compiled Uniswap CCA v2.1.0 artifacts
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

struct CCACheckpoint {
    uint256 clearingPrice;
    uint256 currencyRaisedAtClearingPriceQ96X7;
    uint256 cumulativeMpsPerPrice;
    uint24 cumulativeMps;
    uint64 prev;
    uint64 next;
}

struct CCAAuctionState {
    CCACheckpoint checkpoint;
    uint256 currencyRaised;
    uint256 totalCleared;
    bool isGraduated;
}

interface ICCAFactory {
    function create(address token, uint256 amount, bytes calldata configData, bytes32 salt)
        external
        returns (address);
}

interface ICCA {
    function onTokensReceived() external;
    function clearingPrice() external view returns (uint256);
    function isGraduated() external view returns (bool);
    function submitBid(uint256 maxPriceQ96, uint128 amount, address owner, uint256 prevTickPriceQ96, bytes calldata hookData)
        external
        payable
        returns (uint256);
    function exitBid(uint256 bidId) external;
    function claimTokensBatch(address owner, uint256[] calldata bidIds) external;
    function checkpoint() external returns (CCACheckpoint memory);
}

interface ICCALens {
    function state(address auction) external returns (CCAAuctionState memory);
}

contract PolicyBidE2ETest is Test, ERC1155Holder {
    // Actors
    uint256 treasuryOwnerPk = 0xA11CE;
    address treasuryOwner;
    uint256 broadcasterPk = 0xB0B;
    address broadcaster;
    address recovery = makeAddr("recovery");
    uint256 alphaHotPk = 0x1111;
    address alphaHotKey;
    uint256 betaHotPk = 0x2222;
    address betaHotKey;
    address attacker = makeAddr("attacker");

    // Bloxchain
    BasicAccount basicAccountImpl;
    BasicFactory basicFactory;
    BasicAccount vault;

    // ENSv2 + ERC-8004
    LabelStore labelStore;
    PermissionedRegistry rootRegistry;
    PermissionedRegistry ethRegistry;
    PermissionedRegistry fleetSubregistry;
    VerifiableFactory ensFactory;
    PermissionedResolver resolverImpl;
    PermissionedResolver resolver;
    IdentityRegistryUpgradeable identityRegistry;

    // Uniswap CCA v2.1.0 + PolicyBid
    MockAuctionToken auctionToken;
    ICCAFactory ccaFactory;
    ICCA auction;
    ICCALens ccaLens;
    PolicyBidPolicyGuard policyGuard;
    MockV4PoolManager v4PoolManager;
    PolicyBidLiquidityAdapter liquidityAdapter;

    // Constants
    uint256 constant TICK_SPACING = 1 << 80;
    uint256 constant FLOOR_PRICE = 1 << 86; // 64 * TICK_SPACING
    uint256 constant MAX_BID_PRICE_POLICY = 1 << 88; // 256 * TICK_SPACING
    uint128 constant MAX_BID_AMOUNT = 3 ether;
    uint128 constant MAX_TOTAL_POSITION = 5 ether;
    uint128 constant AUCTION_SUPPLY = 1_000_000 ether;
    bytes32 constant BIDDER_AGENT_ROLE = keccak256("BIDDER_AGENT_ROLE");

    bytes alphaDnsName;
    bytes32 alphaNode;
    bytes betaDnsName;
    bytes32 betaNode;

    function setUp() public {
        treasuryOwner = vm.addr(treasuryOwnerPk);
        broadcaster = vm.addr(broadcasterPk);
        alphaHotKey = vm.addr(alphaHotPk);
        betaHotKey = vm.addr(betaHotPk);

        vm.deal(treasuryOwner, 100 ether);
        vm.deal(broadcaster, 10 ether);
        vm.deal(alphaHotKey, 10 ether);
        vm.deal(betaHotKey, 10 ether);

        // 1. Deploy Bloxchain BasicAccount & BasicFactory, mint BasicAccount vault (1 day timelock)
        basicAccountImpl = new BasicAccount();
        basicFactory = new BasicFactory(address(basicAccountImpl));

        vm.prank(treasuryOwner);
        address cloneAddr = basicFactory.cloneBlox(treasuryOwner, broadcaster, recovery, 1 days);
        vault = BasicAccount(payable(cloneAddr));
        vm.deal(address(vault), 25 ether);

        // 2. Deploy PolicyBid Guard + Mock V4 PoolManager + Liquidity Adapter
        policyGuard = new PolicyBidPolicyGuard();
        v4PoolManager = new MockV4PoolManager();
        liquidityAdapter = new PolicyBidLiquidityAdapter(address(v4PoolManager));

        // 3. Deploy real Uniswap CCA v2.1.0 Factory + Auction + CCALens from compiled 0.8.26 artifacts
        auctionToken = new MockAuctionToken("PolicyBid Demo Token", "PBD", AUCTION_SUPPLY, address(this));
        ccaFactory = ICCAFactory(
            deployCode(
                "../vendor/cca/out/ContinuousClearingAuctionFactory.sol/ContinuousClearingAuctionFactory.json",
                abi.encode(address(0))
            )
        );
        ccaLens = ICCALens(deployCode("../vendor/cca/out/CCALens.sol/CCALens.json"));

        uint64 startBlock = uint64(block.number + 2);
        uint64 endBlock = startBlock + 20;
        uint64 claimBlock = endBlock + 1;
        // 20 blocks * 500_000 mps = 10_000_000 (1e7 = 100%)
        bytes memory stepsData = abi.encodePacked(uint24(500_000), uint40(20));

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

        auction = ICCA(ccaFactory.create(address(auctionToken), AUCTION_SUPPLY, abi.encode(params), bytes32(uint256(1))));
        auctionToken.transfer(address(auction), AUCTION_SUPPLY);
        auction.onTokensReceived();

        // 4. Configure PolicyBidPolicyGuard limits for vault
        vm.startPrank(treasuryOwner);
        policyGuard.configurePolicy(address(vault), MAX_BID_AMOUNT, MAX_TOTAL_POSITION, MAX_BID_PRICE_POLICY, true);
        policyGuard.setPermittedAuction(address(vault), address(auction), true);
        vm.stopPrank();

        // 5. Configure Bloxchain GuardController & RuntimeRBAC on BasicAccount
        _configureBloxchainVault();

        // 6. Deploy ENSv2 + ERC-8004 + Turnstile key-split
        _setupENSv2AndERC8004();
    }

    function _signMetaTx(
        uint256 signerPk,
        EngineBlox.MetaTransaction memory unsignedMetaTx
    ) internal pure returns (EngineBlox.MetaTransaction memory signed) {
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(signerPk, unsignedMetaTx.message);
        unsignedMetaTx.signature = abi.encodePacked(r, s, v);
        return unsignedMetaTx;
    }

    function _configureBloxchainVault() internal {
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

        // Guard config batch: register selectors + whitelist targets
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
            GuardControllerDefinitions.encodeAddTargetToWhitelist(claimTokensBatchSel, address(auction))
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
            GuardControllerDefinitions.encodeAddTargetToWhitelist(exitBidSel, address(auction))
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
            GuardControllerDefinitions.encodeAddTargetToWhitelist(erc20ApproveSel, address(auctionToken))
        );

        EngineBlox.MetaTxParams memory guardMetaParams = vault.createMetaTxParams(
            address(vault),
            GuardControllerDefinitions.GUARD_CONFIG_BATCH_META_SELECTOR,
            EngineBlox.TxAction.SIGN_META_REQUEST_AND_APPROVE,
            1 hours,
            type(uint256).max,
            treasuryOwner
        );
        EngineBlox.MetaTransaction memory guardMetaTx = _signMetaTx(
            treasuryOwnerPk,
            vault.generateUnsignedMetaTransactionForNew(
                treasuryOwner,
                address(vault),
                0,
                0,
                GuardControllerDefinitions.CONTROLLER_CONFIG_BATCH,
                GuardControllerDefinitions.GUARD_CONFIG_BATCH_EXECUTE_SELECTOR,
                GuardControllerDefinitions.guardConfigBatchExecutionParams(guardActions),
                guardMetaParams
            )
        );
        vm.prank(broadcaster);
        vault.guardConfigBatchRequestAndApprove(guardMetaTx);

        // Role config batch: create BIDDER_AGENT_ROLE, add alphaHotKey & betaHotKey, grant scoped permissions
        EngineBlox.TxAction[] memory signOnly = new EngineBlox.TxAction[](1);
        signOnly[0] = EngineBlox.TxAction.SIGN_META_REQUEST_AND_APPROVE;

        EngineBlox.TxAction[] memory execOnly = new EngineBlox.TxAction[](1);
        execOnly[0] = EngineBlox.TxAction.EXECUTE_META_REQUEST_AND_APPROVE;

        EngineBlox.TxAction[] memory ownerDelayActions = new EngineBlox.TxAction[](3);
        ownerDelayActions[0] = EngineBlox.TxAction.EXECUTE_TIME_DELAY_REQUEST;
        ownerDelayActions[1] = EngineBlox.TxAction.EXECUTE_TIME_DELAY_APPROVE;
        ownerDelayActions[2] = EngineBlox.TxAction.EXECUTE_TIME_DELAY_CANCEL;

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
        // BIDDER_AGENT_ROLE can sign requestAndApproveExecution + submitGuardedBid + claimTokensBatch + exitBid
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
        // BROADCASTER_ROLE executes those meta-txs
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
        // OWNER_ROLE holds time-locked approval rights on seedLiquidity & ERC20 approve
        bytes4[] memory hSeed = new bytes4[](1);
        hSeed[0] = seedLiquiditySel;
        roleActions[10] = IRuntimeRBAC.RoleConfigAction(
            IRuntimeRBAC.RoleConfigActionType.ADD_FUNCTION_TO_ROLE,
            RuntimeRBACDefinitions.encodeAddFunctionToRole(
                EngineBlox.OWNER_ROLE,
                EngineBlox.FunctionPermission(
                    seedLiquiditySel,
                    EngineBlox.createBitmapFromActions(ownerDelayActions),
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
                    EngineBlox.createBitmapFromActions(ownerDelayActions),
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
        EngineBlox.MetaTransaction memory roleMetaTx = _signMetaTx(
            treasuryOwnerPk,
            vault.generateUnsignedMetaTransactionForNew(
                treasuryOwner,
                address(vault),
                0,
                0,
                RuntimeRBACDefinitions.ROLE_CONFIG_BATCH,
                RuntimeRBACDefinitions.ROLE_CONFIG_BATCH_EXECUTE_SELECTOR,
                RuntimeRBACDefinitions.roleConfigBatchExecutionParams(roleActions),
                roleMetaParams
            )
        );
        vm.prank(broadcaster);
        vault.roleConfigBatchRequestAndApprove(roleMetaTx);
    }

    function _setupENSv2AndERC8004() internal {
        // Deploy ENSv2 LabelStore, registries, VerifiableFactory, and PermissionedResolver
        labelStore = new LabelStore(IContractNamer(address(0)));
        rootRegistry = new PermissionedRegistry(labelStore, address(this), EACBaseRolesLib.ALL_ROLES);
        ethRegistry = new PermissionedRegistry(labelStore, address(this), EACBaseRolesLib.ALL_ROLES);
        fleetSubregistry = new PermissionedRegistry(labelStore, treasuryOwner, EACBaseRolesLib.ALL_ROLES);

        ensFactory = new VerifiableFactory();
        resolverImpl = new PermissionedResolver(address(this));
        bytes memory initData =
            abi.encodeCall(PermissionedResolver.initialize, (treasuryOwner, EACBaseRolesLib.ALL_ROLES, new bytes[](0)));
        resolver = PermissionedResolver(
            ensFactory.deployProxy(address(resolverImpl), uint256(keccak256(initData)), initData)
        );

        uint64 expiry = uint64(block.timestamp + 365 days);
        rootRegistry.register("eth", address(this), ethRegistry, address(resolver), EACBaseRolesLib.ALL_ROLES, expiry);
        ethRegistry.register(
            "policybid", treasuryOwner, fleetSubregistry, address(resolver), EACBaseRolesLib.ALL_ROLES, expiry
        );

        // Deploy real ERC-8004 IdentityRegistryUpgradeable behind ERC1967Proxy
        HardhatMinimalUUPS minimalImpl = new HardhatMinimalUUPS();
        ERC1967Proxy proxy =
            new ERC1967Proxy(address(minimalImpl), abi.encodeCall(HardhatMinimalUUPS.initialize, (address(0))));
        IdentityRegistryUpgradeable idImpl = new IdentityRegistryUpgradeable();
        HardhatMinimalUUPS(address(proxy)).upgradeToAndCall(
            address(idImpl), abi.encodeCall(IdentityRegistryUpgradeable.initialize, ())
        );
        identityRegistry = IdentityRegistryUpgradeable(address(proxy));

        // Spawn sub-agents alpha.policybid.eth and beta.policybid.eth
        alphaDnsName = NameCoder.encode("alpha.policybid.eth");
        alphaNode = NameCoder.namehash(alphaDnsName, 0);
        betaDnsName = NameCoder.encode("beta.policybid.eth");
        betaNode = NameCoder.namehash(betaDnsName, 0);

        vm.startPrank(treasuryOwner);
        fleetSubregistry.register(
            "alpha", treasuryOwner, IRegistry(address(0)), address(resolver), EACBaseRolesLib.ALL_ROLES, expiry
        );
        fleetSubregistry.register(
            "beta", treasuryOwner, IRegistry(address(0)), address(resolver), EACBaseRolesLib.ALL_ROLES, expiry
        );

        // Register alpha in ERC-8004 and link bidirectionally via ENSIP-25
        uint256 alphaAgentId = identityRegistry.register("http://localhost:3001/agents/alpha.json");
        identityRegistry.setMetadata(alphaAgentId, "ensName", bytes("alpha.policybid.eth"));
        string memory alphaEnsip25Key =
            PolicyBidERC7930.ensip25TextKey(block.chainid, address(identityRegistry), alphaAgentId);
        resolver.setText(alphaNode, alphaEnsip25Key, "1");

        // Publish ENSIP-26 records (agent-context + agent-endpoint[mcp])
        resolver.setText(
            alphaNode,
            "agent-context",
            "PolicyBid Alpha CCA Bidding Sub-Agent behind Bloxchain BasicAccount. Max bid 3 ETH, cap 5 ETH."
        );
        resolver.setText(alphaNode, "agent-endpoint[mcp]", "http://localhost:3001/mcp");

        // Register governed Bloxchain BasicAccount vault via ENSIP-28 (ENSIP-24 data record)
        string memory ensip28Key = PolicyBidERC7930.ensip28DataKey(block.chainid, 0);
        resolver.setData(alphaNode, ensip28Key, abi.encodePacked(address(vault)));
        resolver.setAddr(alphaNode, COIN_TYPE_ETH, abi.encodePacked(address(vault)));

        // Turnstile key-split via ENSv2 Enhanced Access Control (EAC):
        // alphaHotKey can ONLY update "strategy.status" and "bid.quote" on alpha.policybid.eth
        resolver.authorizeTextRoles(alphaDnsName, "strategy.status", alphaHotKey, true);
        resolver.authorizeTextRoles(alphaDnsName, "bid.quote", alphaHotKey, true);
        resolver.authorizeTextRoles(betaDnsName, "strategy.status", betaHotKey, true);
        resolver.authorizeTextRoles(betaDnsName, "bid.quote", betaHotKey, true);
        vm.stopPrank();
    }

    function test_FullPolicyBidLifecycle() public {
        // --- 1. Verify Bloxchain lineage & ENSv2 ENSIP-25/26/28 + Turnstile EAC ---
        assertTrue(basicFactory.isClone(address(vault)), "vault must be cloned from BasicFactory");
        assertEq(resolver.addr(alphaNode), address(vault), "payout addr is governed vault");
        string memory ensip28Key = PolicyBidERC7930.ensip28DataKey(block.chainid, 0);
        assertEq(resolver.data(alphaNode, ensip28Key), abi.encodePacked(address(vault)), "ENSIP-28 vault link");
        string memory ensip25Key = PolicyBidERC7930.ensip25TextKey(block.chainid, address(identityRegistry), 0);
        assertEq(resolver.text(alphaNode, ensip25Key), "1", "ENSIP-25 bidirectional link");
        assertEq(resolver.text(alphaNode, "agent-endpoint[mcp]"), "http://localhost:3001/mcp", "ENSIP-26 MCP");

        // Hot key CAN update its own strategy.status and bid.quote
        vm.startPrank(alphaHotKey);
        resolver.setText(alphaNode, "strategy.status", "POLLING_CCA");
        resolver.setText(alphaNode, "bid.quote", "amount=2ETH,maxPriceQ96=4xFloor");
        assertEq(resolver.text(alphaNode, "strategy.status"), "POLLING_CCA");

        // Hot key CANNOT change payout address -> reverts with EACUnauthorizedAccountRoles
        vm.expectRevert(
            abi.encodeWithSelector(
                IEnhancedAccessControl.EACUnauthorizedAccountRoles.selector,
                PermissionedResolverLib.resource(alphaNode, 0),
                PermissionedResolverLib.ROLE_SET_ADDR,
                alphaHotKey
            )
        );
        resolver.setAddr(alphaNode, attacker);

        // Hot key CANNOT mutate sibling beta.policybid.eth records
        vm.expectRevert(
            abi.encodeWithSelector(
                IEnhancedAccessControl.EACUnauthorizedAccountRoles.selector,
                PermissionedResolverLib.resource(betaNode, 0),
                PermissionedResolverLib.ROLE_SET_TEXT,
                alphaHotKey
            )
        );
        resolver.setText(betaNode, "strategy.status", "HIJACKED");
        vm.stopPrank();

        // --- 2. Poll live auction via CCALens & execute policy-compliant submitBid (Allowed Tx) ---
        vm.roll(block.number + 3); // move into active auction window
        CCAAuctionState memory stateBefore = ccaLens.state(address(auction));
        assertFalse(stateBefore.isGraduated);

        uint256 bidPrice = FLOOR_PRICE * 2; // within MAX_BID_PRICE_POLICY
        uint128 compliantAmount = 2 ether; // <= MAX_BID_AMOUNT (3 ETH) and <= MAX_TOTAL_POSITION (5 ETH)

        bytes memory bidParams = abi.encode(
            address(auction),
            bidPrice,
            compliantAmount,
            address(vault),
            FLOOR_PRICE,
            bytes("")
        );
        EngineBlox.MetaTxParams memory bidMetaParams = vault.createMetaTxParams(
            address(vault),
            GuardControllerDefinitions.REQUEST_AND_APPROVE_EXECUTION_SELECTOR,
            EngineBlox.TxAction.SIGN_META_REQUEST_AND_APPROVE,
            1 hours,
            type(uint256).max,
            alphaHotKey
        );
        EngineBlox.MetaTransaction memory allowedBidMetaTx = _signMetaTx(
            alphaHotPk,
            vault.generateUnsignedMetaTransactionForNew(
                alphaHotKey,
                address(policyGuard),
                compliantAmount,
                0,
                GuardControllerDefinitions.CONTROLLER_OPERATION,
                PolicyBidPolicyGuard.submitGuardedBid.selector,
                bidParams,
                bidMetaParams
            )
        );

        vm.prank(broadcaster);
        uint256 allowedTxId = vault.requestAndApproveExecution(allowedBidMetaTx);
        vm.prank(broadcaster);
        EngineBlox.TxRecord memory allowedRec = vault.getTransaction(allowedTxId);
        assertEq(uint8(allowedRec.status), uint8(EngineBlox.TxStatus.COMPLETED), "Allowed bid completed");
        assertEq(policyGuard.remainingBudget(address(vault)), 3 ether, "Remaining budget 3 ETH");

        uint256[] memory bidIds = policyGuard.getVaultBidIds(address(vault), address(auction));
        assertEq(bidIds.length, 1);

        // --- 3. Rejected Tx A: Over-budget bid blocked by PolicyBidPolicyGuard behind GuardController ---
        uint128 overBudgetAmount = 4 ether; // > MAX_BID_AMOUNT (3 ETH) and > remaining 3 ETH
        bytes memory overBudgetParams = abi.encode(
            address(auction),
            bidPrice,
            overBudgetAmount,
            address(vault),
            FLOOR_PRICE,
            bytes("")
        );
        EngineBlox.MetaTransaction memory overBudgetMetaTx = _signMetaTx(
            alphaHotPk,
            vault.generateUnsignedMetaTransactionForNew(
                alphaHotKey,
                address(policyGuard),
                overBudgetAmount,
                0,
                GuardControllerDefinitions.CONTROLLER_OPERATION,
                PolicyBidPolicyGuard.submitGuardedBid.selector,
                overBudgetParams,
                bidMetaParams
            )
        );

        uint256 vaultBalBefore = address(vault).balance;
        vm.prank(broadcaster);
        uint256 rejectedTxId = vault.requestAndApproveExecution(overBudgetMetaTx);
        vm.prank(broadcaster);
        EngineBlox.TxRecord memory rejectedRec = vault.getTransaction(rejectedTxId);
        assertEq(uint8(rejectedRec.status), uint8(EngineBlox.TxStatus.FAILED), "Over-budget bid rejected");
        assertEq(address(vault).balance, vaultBalBefore, "No ETH left vault on rejected bid");

        // --- 4. Rejected Tx B: Direct CCA bypass blocked at GuardController gate (TargetNotWhitelisted / NoPermission) ---
        bytes memory directCcaParams = abi.encode(bidPrice, uint128(1 ether), address(vault), FLOOR_PRICE, bytes(""));
        EngineBlox.MetaTransaction memory bypassMetaTx = _signMetaTx(
            alphaHotPk,
            vault.generateUnsignedMetaTransactionForNew(
                alphaHotKey,
                address(auction),
                1 ether,
                0,
                GuardControllerDefinitions.CONTROLLER_OPERATION,
                ICCA.submitBid.selector,
                directCcaParams,
                bidMetaParams
            )
        );
        vm.prank(broadcaster);
        vm.expectRevert(); // GuardController rejects unregistered/unwhitelisted direct CCA call
        vault.requestAndApproveExecution(bypassMetaTx);

        // --- 5. Graduate CCA & claim tokens via claimTokensBatch() ---
        vm.roll(block.number + 25); // past endBlock and claimBlock
        CCAAuctionState memory stateAfter = ccaLens.state(address(auction));
        assertTrue(stateAfter.isGraduated, "Auction graduated via CCALens");

        // Exit bid then claimTokensBatch via BasicAccount
        bytes memory exitParams = abi.encode(bidIds[0]);
        EngineBlox.MetaTransaction memory exitMetaTx = _signMetaTx(
            alphaHotPk,
            vault.generateUnsignedMetaTransactionForNew(
                alphaHotKey,
                address(auction),
                0,
                0,
                GuardControllerDefinitions.CONTROLLER_OPERATION,
                ICCA.exitBid.selector,
                exitParams,
                bidMetaParams
            )
        );
        vm.prank(broadcaster);
        vault.requestAndApproveExecution(exitMetaTx);

        bytes memory claimParams = abi.encode(address(vault), bidIds);
        EngineBlox.MetaTransaction memory claimMetaTx = _signMetaTx(
            alphaHotPk,
            vault.generateUnsignedMetaTransactionForNew(
                alphaHotKey,
                address(auction),
                0,
                0,
                GuardControllerDefinitions.CONTROLLER_OPERATION,
                ICCA.claimTokensBatch.selector,
                claimParams,
                bidMetaParams
            )
        );
        vm.prank(broadcaster);
        uint256 claimTxId = vault.requestAndApproveExecution(claimMetaTx);
        vm.prank(broadcaster);
        EngineBlox.TxRecord memory claimRec = vault.getTransaction(claimTxId);
        assertEq(uint8(claimRec.status), uint8(EngineBlox.TxStatus.COMPLETED), "claimTokensBatch succeeded");

        uint256 claimedTokens = auctionToken.balanceOf(address(vault));
        assertGt(claimedTokens, 0, "Vault received claimed auction tokens");

        // --- 6. Sensitive post-auction Uniswap v4 liquidity move staged in 1-90 day Bloxchain timelock ---
        uint256 lpTokens = claimedTokens / 2;
        uint256 lpEth = 1 ether;

        // Stage ERC20 approve + seedLiquidity in time-locked queue (1 day timelock)
        vm.startPrank(treasuryOwner);
        uint256 approveTxId = vault.executeWithTimeLock(
            address(auctionToken),
            0,
            IERC20.approve.selector,
            abi.encode(address(liquidityAdapter), lpTokens),
            0,
            GuardControllerDefinitions.CONTROLLER_OPERATION
        );
        uint256 lpTxId = vault.executeWithTimeLock(
            address(liquidityAdapter),
            lpEth,
            PolicyBidLiquidityAdapter.seedLiquidity.selector,
            abi.encode(address(auction), address(auctionToken), lpTokens, uint160(1 << 96), int24(-600), int24(600)),
            0,
            GuardControllerDefinitions.CONTROLLER_OPERATION
        );

        // Premature approval before 1-day timelock must revert with BeforeReleaseTime
        EngineBlox.TxRecord memory lpPending = vault.getTransaction(lpTxId);
        assertEq(uint8(lpPending.status), uint8(EngineBlox.TxStatus.PENDING));
        vm.expectRevert(
            abi.encodeWithSelector(
                SharedValidation.BeforeReleaseTime.selector, lpPending.releaseTime, block.timestamp
            )
        );
        vault.approveTimeLockExecution(lpTxId);

        // Fast-forward past 1-day review-before-settle timelock and execute
        vm.warp(block.timestamp + 1 days + 1);
        vault.approveTimeLockExecution(approveTxId);
        vault.approveTimeLockExecution(lpTxId);
        vm.stopPrank();

        assertEq(liquidityAdapter.positionCount(), 1, "Uniswap v4 LP seeded after timelock");
    }

    function test_MaxBidPriceAndCumulativeBudgetEnforced() public {
        vm.roll(block.number + 3);

        EngineBlox.MetaTxParams memory bidMetaParams = vault.createMetaTxParams(
            address(vault),
            GuardControllerDefinitions.REQUEST_AND_APPROVE_EXECUTION_SELECTOR,
            EngineBlox.TxAction.SIGN_META_REQUEST_AND_APPROVE,
            1 hours,
            type(uint256).max,
            alphaHotKey
        );

        // 1. Price above MAX_BID_PRICE_POLICY fails inside PolicyBidPolicyGuard
        uint256 tooHighPrice = MAX_BID_PRICE_POLICY + TICK_SPACING;
        bytes memory highPriceParams = abi.encode(
            address(auction),
            tooHighPrice,
            uint128(1 ether),
            address(vault),
            FLOOR_PRICE,
            bytes("")
        );
        EngineBlox.MetaTransaction memory highPriceMetaTx = _signMetaTx(
            alphaHotPk,
            vault.generateUnsignedMetaTransactionForNew(
                alphaHotKey,
                address(policyGuard),
                1 ether,
                0,
                GuardControllerDefinitions.CONTROLLER_OPERATION,
                PolicyBidPolicyGuard.submitGuardedBid.selector,
                highPriceParams,
                bidMetaParams
            )
        );
        vm.prank(broadcaster);
        uint256 highPriceTxId = vault.requestAndApproveExecution(highPriceMetaTx);
        vm.prank(broadcaster);
        assertEq(uint8(vault.getTransaction(highPriceTxId).status), uint8(EngineBlox.TxStatus.FAILED));

        // 2. Two compliant 2.5 ETH bids: first succeeds (2.5 <= 5), second succeeds (5.0 <= 5), third (0.1 ETH) fails cumulative cap
        for (uint256 i = 0; i < 2; i++) {
            bytes memory okParams = abi.encode(
                address(auction),
                FLOOR_PRICE * 2,
                uint128(2.5 ether),
                address(vault),
                FLOOR_PRICE,
                bytes("")
            );
            EngineBlox.MetaTransaction memory okTx = _signMetaTx(
                alphaHotPk,
                vault.generateUnsignedMetaTransactionForNew(
                    alphaHotKey,
                    address(policyGuard),
                    2.5 ether,
                    0,
                    GuardControllerDefinitions.CONTROLLER_OPERATION,
                    PolicyBidPolicyGuard.submitGuardedBid.selector,
                    okParams,
                    bidMetaParams
                )
            );
            vm.prank(broadcaster);
            uint256 txId = vault.requestAndApproveExecution(okTx);
            vm.prank(broadcaster);
            assertEq(uint8(vault.getTransaction(txId).status), uint8(EngineBlox.TxStatus.COMPLETED));
        }

        assertEq(policyGuard.remainingBudget(address(vault)), 0);

        bytes memory overCapParams = abi.encode(
            address(auction),
            FLOOR_PRICE * 2,
            uint128(0.1 ether),
            address(vault),
            FLOOR_PRICE,
            bytes("")
        );
        EngineBlox.MetaTransaction memory overCapTx = _signMetaTx(
            alphaHotPk,
            vault.generateUnsignedMetaTransactionForNew(
                alphaHotKey,
                address(policyGuard),
                0.1 ether,
                0,
                GuardControllerDefinitions.CONTROLLER_OPERATION,
                PolicyBidPolicyGuard.submitGuardedBid.selector,
                overCapParams,
                bidMetaParams
            )
        );
        vm.prank(broadcaster);
        uint256 overCapTxId = vault.requestAndApproveExecution(overCapTx);
        vm.prank(broadcaster);
        assertEq(uint8(vault.getTransaction(overCapTxId).status), uint8(EngineBlox.TxStatus.FAILED));
    }

    function test_AgentCannotStageOrBypassLiquidityTimelock() public {
        // Sub-agent hot key cannot call executeWithTimeLock for Uniswap v4 liquidity moves
        vm.prank(alphaHotKey);
        vm.expectRevert(abi.encodeWithSelector(SharedValidation.NoPermission.selector, alphaHotKey));
        vault.executeWithTimeLock(
            address(liquidityAdapter),
            1 ether,
            PolicyBidLiquidityAdapter.seedLiquidity.selector,
            abi.encode(address(auction), address(auctionToken), 100 ether, uint160(1 << 96), int24(-600), int24(600)),
            0,
            GuardControllerDefinitions.CONTROLLER_OPERATION
        );

        // Owner can stage and cancel during the review-before-settle period
        vm.startPrank(treasuryOwner);
        uint256 lpTxId = vault.executeWithTimeLock(
            address(liquidityAdapter),
            1 ether,
            PolicyBidLiquidityAdapter.seedLiquidity.selector,
            abi.encode(address(auction), address(auctionToken), 100 ether, uint160(1 << 96), int24(-600), int24(600)),
            0,
            GuardControllerDefinitions.CONTROLLER_OPERATION
        );
        vault.cancelTimeLockExecution(lpTxId);
        EngineBlox.TxRecord memory cancelled = vault.getTransaction(lpTxId);
        assertEq(uint8(cancelled.status), uint8(EngineBlox.TxStatus.CANCELLED));
        vm.stopPrank();
    }
}
