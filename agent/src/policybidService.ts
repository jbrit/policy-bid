import {
  decodeErrorResult,
  encodeAbiParameters,
  formatEther,
  keccak256,
  parseAbiParameters,
  parseEther,
  toBytes,
  toFunctionSelector,
  type Address,
  type Hex
} from "viem";
import {
  basicAccountAbi,
  basicFactoryAbi,
  ccaAbi,
  ccaLensAbi,
  erc20Abi,
  identityRegistryAbi,
  liquidityAdapterAbi,
  permissionedResolverAbi,
  policyGuardAbi
} from "./abis.js";
import {
  accounts,
  ensip25TextKey,
  loadManifest,
  publicClient,
  testClient,
  walletFor,
  type DeploymentManifest
} from "./config.js";

const CONTROLLER_OPERATION = keccak256(toBytes("CONTROLLER_OPERATION"));
const REQUEST_AND_APPROVE_SELECTOR = toFunctionSelector(
  "requestAndApproveExecution(((uint256,uint256,uint8,(address,address,uint256,uint256,bytes32,bytes4,bytes),bytes32,bytes32,(address,uint256,address,uint256)),(uint256,uint256,address,bytes4,uint8,uint256,uint256,address),bytes32,bytes,bytes))"
);
const SUBMIT_GUARDED_BID_SELECTOR = toFunctionSelector(
  "submitGuardedBid(address,uint256,uint128,address,uint256,bytes)"
);
const CLAIM_TOKENS_BATCH_SELECTOR = toFunctionSelector("claimTokensBatch(address,uint256[])");
const EXIT_BID_SELECTOR = toFunctionSelector("exitBid(uint256)");
const CCA_DIRECT_SUBMIT_SELECTOR = toFunctionSelector(
  "submitBid(uint256,uint128,address,uint256,bytes)"
);
const SEED_LIQUIDITY_SELECTOR = toFunctionSelector(
  "seedLiquidity(address,address,uint256,uint160,int24,int24)"
);
const ERC20_APPROVE_SELECTOR = toFunctionSelector("approve(address,uint256)");

const TX_STATUS_NAMES = [
  "UNDEFINED",
  "PENDING",
  "CANCELLED",
  "COMPLETED",
  "FAILED",
  "REJECTED"
] as const;

export interface ActionLogEntry {
  id: string;
  timestamp: string;
  kind: "POLL" | "ALLOWED_TX" | "REJECTED_TX" | "ENS_WRITE" | "EAC_BLOCK" | "CLAIM" | "TIMELOCK";
  title: string;
  detail: string;
  txHash?: string;
  txId?: string;
  status: "SUCCESS" | "BLOCKED" | "PENDING";
}

const activityFeed: ActionLogEntry[] = [];

function pushActivity(entry: Omit<ActionLogEntry, "id" | "timestamp">) {
  activityFeed.unshift({
    id: `${Date.now()}-${Math.random().toString(36).slice(2, 7)}`,
    timestamp: new Date().toISOString(),
    ...entry
  });
  if (activityFeed.length > 50) activityFeed.pop();
}

function serializeBigInts<T>(val: T): T {
  return JSON.parse(
    JSON.stringify(val, (_k, v) => (typeof v === "bigint" ? v.toString() : v))
  ) as T;
}

async function signAndExecuteMetaTx(params: {
  manifest: DeploymentManifest;
  signerAccount: typeof accounts.alphaHot;
  target: Address;
  valueWei: bigint;
  selector: Hex;
  executionParams: Hex;
}) {
  const { manifest, signerAccount, target, valueWei, selector, executionParams } = params;

  const metaTxParams = await publicClient.readContract({
    address: manifest.vault,
    abi: basicAccountAbi,
    functionName: "createMetaTxParams",
    args: [
      manifest.vault,
      REQUEST_AND_APPROVE_SELECTOR,
      3, // TxAction.SIGN_META_REQUEST_AND_APPROVE
      3600n,
      BigInt("0xffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff"),
      signerAccount.address
    ]
  });

  const unsignedMetaTx = await publicClient.readContract({
    address: manifest.vault,
    abi: basicAccountAbi,
    functionName: "generateUnsignedMetaTransactionForNew",
    args: [
      signerAccount.address,
      target,
      valueWei,
      0n,
      CONTROLLER_OPERATION,
      selector,
      executionParams,
      metaTxParams
    ]
  });

  // EngineBlox recovers raw ECDSA signature over EIP-712 digest `message`
  const signature = await signerAccount.sign({ hash: unsignedMetaTx.message });
  const signedMetaTx = { ...unsignedMetaTx, signature };

  const broadcasterWallet = walletFor(accounts.broadcaster);
  const txHash = await broadcasterWallet.writeContract({
    address: manifest.vault,
    abi: basicAccountAbi,
    functionName: "requestAndApproveExecution",
    args: [signedMetaTx]
  });

  const receipt = await publicClient.waitForTransactionReceipt({ hash: txHash });
  const txCount = await publicClient.readContract({
    address: manifest.vault,
    abi: basicAccountAbi,
    functionName: "getTransactionCount",
    account: accounts.broadcaster.address
  });

  const txRecord = await publicClient.readContract({
    address: manifest.vault,
    abi: basicAccountAbi,
    functionName: "getTransaction",
    args: [txCount],
    account: accounts.broadcaster.address
  });

  let decodedRevert: string | null = null;
  for (const log of receipt.logs) {
    if (log.address.toLowerCase() === manifest.vault.toLowerCase()) {
      try {
        const resultHex = `0x${log.data.slice(130)}` as Hex;
        if (resultHex.length > 10) {
          const decoded = decodeErrorResult({ abi: policyGuardAbi, data: resultHex });
          decodedRevert = `${decoded.errorName}(${(decoded.args ?? []).map(String).join(", ")})`;
        }
      } catch {
        // ignore non-matching logs
      }
    }
  }

  return { txHash, txId: txCount, txRecord, decodedRevert };
}

export async function getSystemState() {
  const manifest = loadManifest();
  const blockNumber = await publicClient.getBlockNumber();
  const block = await publicClient.getBlock({ blockNumber });

  // Simulate CCALens.state(auction) unless before startBlock (CCALens reverts AuctionNotStarted before startBlock)
  let ccaState: {
    clearingPrice: string;
    currencyRaised: string;
    totalCleared: string;
    isGraduated: boolean;
    cumulativeMps: number;
    started: boolean;
  };

  if (Number(blockNumber) < manifest.startBlock) {
    const clearingPrice = await publicClient.readContract({
      address: manifest.auction,
      abi: ccaAbi,
      functionName: "clearingPrice"
    });
    const isGraduated = await publicClient.readContract({
      address: manifest.auction,
      abi: ccaAbi,
      functionName: "isGraduated"
    });
    ccaState = {
      clearingPrice: clearingPrice.toString(),
      currencyRaised: "0",
      totalCleared: "0",
      isGraduated,
      cumulativeMps: 0,
      started: false
    };
  } else {
    const sim = await publicClient.simulateContract({
      address: manifest.ccaLens,
      abi: ccaLensAbi,
      functionName: "state",
      args: [manifest.auction]
    });
    ccaState = {
      clearingPrice: sim.result.checkpoint.clearingPrice.toString(),
      currencyRaised: sim.result.currencyRaised.toString(),
      totalCleared: sim.result.totalCleared.toString(),
      isGraduated: sim.result.isGraduated,
      cumulativeMps: Number(sim.result.checkpoint.cumulativeMps),
      started: true
    };
  }

  const [
    isClone,
    vaultEthBal,
    vaultTokenBal,
    timeLockPeriod,
    vaultPolicy,
    remainingBudget,
    bidIds,
    pendingTxIds,
    txCount,
    lpCount,
    alphaContext,
    alphaMcp,
    alphaStatus,
    alphaQuote,
    alphaAddr,
    alphaEnsip28,
    alphaEnsip25,
    betaContext,
    betaMcp,
    betaStatus,
    alphaErc8004Owner,
    alphaErc8004EnsMeta
  ] = await Promise.all([
    publicClient.readContract({
      address: manifest.basicFactory,
      abi: basicFactoryAbi,
      functionName: "isClone",
      args: [manifest.vault]
    }),
    publicClient.getBalance({ address: manifest.vault }),
    publicClient.readContract({
      address: manifest.auctionToken,
      abi: erc20Abi,
      functionName: "balanceOf",
      args: [manifest.vault]
    }),
    publicClient.readContract({
      address: manifest.vault,
      abi: basicAccountAbi,
      functionName: "getTimeLockPeriod"
    }),
    publicClient.readContract({
      address: manifest.policyGuard,
      abi: policyGuardAbi,
      functionName: "vaultPolicies",
      args: [manifest.vault]
    }),
    publicClient.readContract({
      address: manifest.policyGuard,
      abi: policyGuardAbi,
      functionName: "remainingBudget",
      args: [manifest.vault]
    }),
    publicClient.readContract({
      address: manifest.policyGuard,
      abi: policyGuardAbi,
      functionName: "getVaultBidIds",
      args: [manifest.vault, manifest.auction]
    }),
    publicClient.readContract({
      address: manifest.vault,
      abi: basicAccountAbi,
      functionName: "getPendingTransactions",
      account: accounts.owner.address
    }),
    publicClient.readContract({
      address: manifest.vault,
      abi: basicAccountAbi,
      functionName: "getTransactionCount",
      account: accounts.owner.address
    }),
    publicClient.readContract({
      address: manifest.liquidityAdapter,
      abi: liquidityAdapterAbi,
      functionName: "positionCount"
    }),
    publicClient.readContract({
      address: manifest.resolver,
      abi: permissionedResolverAbi,
      functionName: "text",
      args: [manifest.alphaNode, "agent-context"]
    }),
    publicClient.readContract({
      address: manifest.resolver,
      abi: permissionedResolverAbi,
      functionName: "text",
      args: [manifest.alphaNode, "agent-endpoint[mcp]"]
    }),
    publicClient.readContract({
      address: manifest.resolver,
      abi: permissionedResolverAbi,
      functionName: "text",
      args: [manifest.alphaNode, "strategy.status"]
    }),
    publicClient.readContract({
      address: manifest.resolver,
      abi: permissionedResolverAbi,
      functionName: "text",
      args: [manifest.alphaNode, "bid.quote"]
    }),
    publicClient.readContract({
      address: manifest.resolver,
      abi: permissionedResolverAbi,
      functionName: "addr",
      args: [manifest.alphaNode]
    }),
    publicClient.readContract({
      address: manifest.resolver,
      abi: permissionedResolverAbi,
      functionName: "data",
      args: [manifest.alphaNode, manifest.ensip28Key]
    }),
    publicClient.readContract({
      address: manifest.resolver,
      abi: permissionedResolverAbi,
      functionName: "text",
      args: [manifest.alphaNode, ensip25TextKey(manifest.chainId, manifest.identityRegistry, 0)]
    }),
    publicClient.readContract({
      address: manifest.resolver,
      abi: permissionedResolverAbi,
      functionName: "text",
      args: [manifest.betaNode, "agent-context"]
    }),
    publicClient.readContract({
      address: manifest.resolver,
      abi: permissionedResolverAbi,
      functionName: "text",
      args: [manifest.betaNode, "agent-endpoint[mcp]"]
    }),
    publicClient.readContract({
      address: manifest.resolver,
      abi: permissionedResolverAbi,
      functionName: "text",
      args: [manifest.betaNode, "strategy.status"]
    }),
    publicClient.readContract({
      address: manifest.identityRegistry,
      abi: identityRegistryAbi,
      functionName: "ownerOf",
      args: [0n]
    }),
    publicClient.readContract({
      address: manifest.identityRegistry,
      abi: identityRegistryAbi,
      functionName: "getMetadata",
      args: [0n, "ensName"]
    })
  ]);

  const txHistory =
    txCount > 0n
      ? await publicClient.readContract({
          address: manifest.vault,
          abi: basicAccountAbi,
          functionName: "getTransactionHistory",
          args: [1n, txCount],
          account: accounts.owner.address
        })
      : [];

  const positions = [];
  for (let i = 0n; i < lpCount; i++) {
    const pos = await publicClient.readContract({
      address: manifest.liquidityAdapter,
      abi: liquidityAdapterAbi,
      functionName: "positions",
      args: [i]
    });
    positions.push({
      positionId: pos[0].toString(),
      vault: pos[1],
      auction: pos[2],
      token: pos[3],
      tokenAmount: formatEther(pos[4]),
      currencyAmount: formatEther(pos[5]),
      sqrtPriceX96: pos[6].toString(),
      tickLower: pos[7],
      tickUpper: pos[8],
      timestamp: Number(pos[9])
    });
  }

  return serializeBigInts({
    manifest,
    chain: {
      blockNumber: Number(blockNumber),
      timestamp: Number(block.timestamp)
    },
    vault: {
      address: manifest.vault,
      isFactoryClone: isClone,
      ethBalance: formatEther(vaultEthBal),
      tokenBalance: formatEther(vaultTokenBal),
      timeLockSeconds: Number(timeLockPeriod),
      pendingTxIds: pendingTxIds.map((x) => x.toString()),
      txHistory: txHistory.map((r) => ({
        txId: r.txId.toString(),
        status: TX_STATUS_NAMES[r.status] ?? String(r.status),
        releaseTime: Number(r.releaseTime),
        target: r.params.target,
        valueEth: formatEther(r.params.value),
        selector: r.params.executionSelector,
        requester: r.params.requester
      }))
    },
    policy: {
      configured: vaultPolicy[0],
      active: vaultPolicy[1],
      maxBidAmountEth: formatEther(vaultPolicy[2]),
      maxTotalPositionEth: formatEther(vaultPolicy[3]),
      maxBidPriceQ96: vaultPolicy[4].toString(),
      totalSpentEth: formatEther(vaultPolicy[5]),
      remainingBudgetEth: formatEther(remainingBudget),
      bidIds: bidIds.map((b) => b.toString())
    },
    cca: ccaState,
    ens: {
      alpha: {
        name: "alpha.policybid.eth",
        node: manifest.alphaNode,
        hotKey: accounts.alphaHot.address,
        agentContext: alphaContext,
        mcpEndpoint: alphaMcp,
        strategyStatus: alphaStatus || "IDLE",
        bidQuote: alphaQuote || "NONE",
        payoutAddr: alphaAddr,
        ensip28VaultData: alphaEnsip28,
        ensip25Key: ensip25TextKey(manifest.chainId, manifest.identityRegistry, 0),
        ensip25Verified: alphaEnsip25 === "1",
        erc8004Owner: alphaErc8004Owner,
        erc8004EnsName: Buffer.from(alphaErc8004EnsMeta.slice(2), "hex").toString("utf8")
      },
      beta: {
        name: "beta.policybid.eth",
        node: manifest.betaNode,
        hotKey: accounts.betaHot.address,
        agentContext: betaContext,
        mcpEndpoint: betaMcp,
        strategyStatus: betaStatus || "IDLE"
      }
    },
    liquidityPositions: positions,
    activityFeed
  });
}

export async function pollAuctionAndPublishHeartbeat() {
  const manifest = loadManifest();
  let currentBlock = await publicClient.getBlockNumber();
  if (Number(currentBlock) < manifest.startBlock) {
    const blocksNeeded = manifest.startBlock - Number(currentBlock) + 1;
    await testClient.mine({ blocks: blocksNeeded });
    currentBlock = await publicClient.getBlockNumber();
  }

  const sim = await publicClient.simulateContract({
    address: manifest.ccaLens,
    abi: ccaLensAbi,
    functionName: "state",
    args: [manifest.auction]
  });

  const statusText = `ACTIVE_POLL@blk=${currentBlock}|mps=${sim.result.checkpoint.cumulativeMps}|graduated=${sim.result.isGraduated}`;
  const hotWallet = walletFor(accounts.alphaHot);
  const txHash = await hotWallet.writeContract({
    address: manifest.resolver,
    abi: permissionedResolverAbi,
    functionName: "setText",
    args: [manifest.alphaNode, "strategy.status", statusText]
  });
  await publicClient.waitForTransactionReceipt({ hash: txHash });

  pushActivity({
    kind: "POLL",
    title: "Polled CCALens & Updated ENSv2 strategy.status",
    detail: statusText,
    txHash,
    status: "SUCCESS"
  });

  return { blockNumber: Number(currentBlock), cca: serializeBigInts(sim.result), txHash };
}

export async function executeAllowedBid(amountEth = "2", priceMultiplier = 2n) {
  const manifest = loadManifest();
  const currentBlock = await publicClient.getBlockNumber();
  if (Number(currentBlock) < manifest.startBlock) {
    await testClient.mine({ blocks: manifest.startBlock - Number(currentBlock) + 1 });
  }

  const amountWei = parseEther(amountEth);
  const floorQ96 = BigInt(manifest.floorPriceQ96);
  const bidPriceQ96 = floorQ96 * priceMultiplier;

  // Publish pre-trade quote via ENSv2 Turnstile hot key
  const hotWallet = walletFor(accounts.alphaHot);
  const quoteHash = await hotWallet.writeContract({
    address: manifest.resolver,
    abi: permissionedResolverAbi,
    functionName: "setText",
    args: [
      manifest.alphaNode,
      "bid.quote",
      `amount=${amountEth}ETH|maxPriceQ96=${bidPriceQ96.toString()}|policy=COMPLIANT`
    ]
  });
  await publicClient.waitForTransactionReceipt({ hash: quoteHash });

  const executionParams = encodeAbiParameters(
    parseAbiParameters("address, uint256, uint128, address, uint256, bytes"),
    [manifest.auction, bidPriceQ96, amountWei, manifest.vault, floorQ96, "0x"]
  );

  const res = await signAndExecuteMetaTx({
    manifest,
    signerAccount: accounts.alphaHot,
    target: manifest.policyGuard,
    valueWei: amountWei,
    selector: SUBMIT_GUARDED_BID_SELECTOR,
    executionParams
  });

  const statusName = TX_STATUS_NAMES[res.txRecord.status] ?? "UNKNOWN";
  pushActivity({
    kind: "ALLOWED_TX",
    title: `Allowed Bid Executed (${amountEth} ETH)`,
    detail: `GuardController -> PolicyBidPolicyGuard -> CCA.submitBid() | TxStatus=${statusName}`,
    txHash: res.txHash,
    txId: res.txId.toString(),
    status: statusName === "COMPLETED" ? "SUCCESS" : "BLOCKED"
  });

  return serializeBigInts({
    txHash: res.txHash,
    txId: res.txId.toString(),
    status: statusName,
    amountEth
  });
}

export async function executeRejectedOverBudgetBid(amountEth = "4") {
  const manifest = loadManifest();
  const currentBlock = await publicClient.getBlockNumber();
  if (Number(currentBlock) < manifest.startBlock) {
    await testClient.mine({ blocks: manifest.startBlock - Number(currentBlock) + 1 });
  }

  const amountWei = parseEther(amountEth);
  const floorQ96 = BigInt(manifest.floorPriceQ96);
  const bidPriceQ96 = floorQ96 * 2n;

  const executionParams = encodeAbiParameters(
    parseAbiParameters("address, uint256, uint128, address, uint256, bytes"),
    [manifest.auction, bidPriceQ96, amountWei, manifest.vault, floorQ96, "0x"]
  );

  const res = await signAndExecuteMetaTx({
    manifest,
    signerAccount: accounts.alphaHot,
    target: manifest.policyGuard,
    valueWei: amountWei,
    selector: SUBMIT_GUARDED_BID_SELECTOR,
    executionParams
  });

  const statusName = TX_STATUS_NAMES[res.txRecord.status] ?? "UNKNOWN";
  pushActivity({
    kind: "REJECTED_TX",
    title: `Over-Budget Bid Blocked (${amountEth} ETH)`,
    detail: `GuardController recorded TxStatus=${statusName}: ${res.decodedRevert ?? "PolicyLimitExceeded"} (0 ETH spent)`,
    txHash: res.txHash,
    txId: res.txId.toString(),
    status: "BLOCKED"
  });

  return serializeBigInts({
    txHash: res.txHash,
    txId: res.txId.toString(),
    status: statusName,
    reason: res.decodedRevert ?? "PolicyLimitExceeded"
  });
}

export async function executeRejectedDirectBypass() {
  const manifest = loadManifest();
  const floorQ96 = BigInt(manifest.floorPriceQ96);
  const directParams = encodeAbiParameters(
    parseAbiParameters("uint256, uint128, address, uint256, bytes"),
    [floorQ96 * 2n, parseEther("1"), manifest.vault, floorQ96, "0x"]
  );

  try {
    await signAndExecuteMetaTx({
      manifest,
      signerAccount: accounts.alphaHot,
      target: manifest.auction,
      valueWei: parseEther("1"),
      selector: CCA_DIRECT_SUBMIT_SELECTOR,
      executionParams: directParams
    });
    return { blocked: false, reason: "Unexpectedly succeeded" };
  } catch (err) {
    const message = err instanceof Error ? err.message : String(err);
    const shortReason = message.includes("ResourceNotFound")
      ? "ResourceNotFound (Unregistered CCA.submitBid selector)"
      : message.includes("TargetNotWhitelisted")
        ? "TargetNotWhitelisted"
        : message.slice(0, 140);
    pushActivity({
      kind: "REJECTED_TX",
      title: "Direct CCA Bypass Blocked by GuardController",
      detail: `GuardController reverted at gate: ${shortReason}`,
      status: "BLOCKED"
    });
    return { blocked: true, reason: shortReason };
  }
}

export async function testHotkeyPayoutGuard() {
  const manifest = loadManifest();
  const hotWallet = walletFor(accounts.alphaHot);

  try {
    await hotWallet.writeContract({
      address: manifest.resolver,
      abi: permissionedResolverAbi,
      functionName: "setAddr",
      args: [manifest.alphaNode, accounts.attacker.address]
    });
    return { blocked: false, reason: "Unexpectedly succeeded" };
  } catch (err) {
    const message = err instanceof Error ? err.message : String(err);
    const reason = message.includes("EACUnauthorizedAccountRoles")
      ? "EACUnauthorizedAccountRoles (Hot key restricted to strategy.status & bid.quote)"
      : message.slice(0, 160);
    pushActivity({
      kind: "EAC_BLOCK",
      title: "Turnstile Key-Split Blocked Payout Hijack",
      detail: reason,
      status: "BLOCKED"
    });
    return { blocked: true, reason };
  }
}

export async function graduateAndClaimBatch() {
  const manifest = loadManifest();
  const bidIds = await publicClient.readContract({
    address: manifest.policyGuard,
    abi: policyGuardAbi,
    functionName: "getVaultBidIds",
    args: [manifest.vault, manifest.auction]
  });
  if (bidIds.length === 0) {
    throw new Error("No bids placed yet. Execute an Allowed Bid first.");
  }

  let currentBlock = await publicClient.getBlockNumber();
  if (Number(currentBlock) <= manifest.claimBlock) {
    await testClient.mine({ blocks: manifest.claimBlock - Number(currentBlock) + 2 });
    currentBlock = await publicClient.getBlockNumber();
  }

  const sim = await publicClient.simulateContract({
    address: manifest.ccaLens,
    abi: ccaLensAbi,
    functionName: "state",
    args: [manifest.auction]
  });

  if (!sim.result.isGraduated) {
    throw new Error("Auction did not graduate yet (insufficient currency raised).");
  }

  // Exit each bid then claimTokensBatch
  for (const bidId of bidIds) {
    const exitParams = encodeAbiParameters(parseAbiParameters("uint256"), [bidId]);
    await signAndExecuteMetaTx({
      manifest,
      signerAccount: accounts.alphaHot,
      target: manifest.auction,
      valueWei: 0n,
      selector: EXIT_BID_SELECTOR,
      executionParams: exitParams
    });
  }

  const claimParams = encodeAbiParameters(parseAbiParameters("address, uint256[]"), [
    manifest.vault,
    [...bidIds]
  ]);
  const claimRes = await signAndExecuteMetaTx({
    manifest,
    signerAccount: accounts.alphaHot,
    target: manifest.auction,
    valueWei: 0n,
    selector: CLAIM_TOKENS_BATCH_SELECTOR,
    executionParams: claimParams
  });

  const tokenBalance = await publicClient.readContract({
    address: manifest.auctionToken,
    abi: erc20Abi,
    functionName: "balanceOf",
    args: [manifest.vault]
  });

  const hotWallet = walletFor(accounts.alphaHot);
  await hotWallet.writeContract({
    address: manifest.resolver,
    abi: permissionedResolverAbi,
    functionName: "setText",
    args: [
      manifest.alphaNode,
      "strategy.status",
      `CLAIMED_BATCH|tokens=${formatEther(tokenBalance)}PBID`
    ]
  });

  pushActivity({
    kind: "CLAIM",
    title: "Auction Graduated & claimTokensBatch() Executed",
    detail: `isGraduated()=true at blk=${currentBlock} -> Vault claimed ${formatEther(tokenBalance)} PBID`,
    txHash: claimRes.txHash,
    txId: claimRes.txId.toString(),
    status: "SUCCESS"
  });

  return serializeBigInts({
    txHash: claimRes.txHash,
    claimedTokens: formatEther(tokenBalance),
    isGraduated: sim.result.isGraduated
  });
}

export async function stageUniswapV4Liquidity() {
  const manifest = loadManifest();
  const tokenBal = await publicClient.readContract({
    address: manifest.auctionToken,
    abi: erc20Abi,
    functionName: "balanceOf",
    args: [manifest.vault]
  });
  if (tokenBal === 0n) {
    throw new Error("Vault has 0 auction tokens. Claim graduated tokens first.");
  }

  const lpTokens = tokenBal / 2n;
  const lpEth = parseEther("1");
  const ownerWallet = walletFor(accounts.owner);

  const approveParams = encodeAbiParameters(parseAbiParameters("address, uint256"), [
    manifest.liquidityAdapter,
    lpTokens
  ]);
  const approveHash = await ownerWallet.writeContract({
    address: manifest.vault,
    abi: basicAccountAbi,
    functionName: "executeWithTimeLock",
    args: [
      manifest.auctionToken,
      0n,
      ERC20_APPROVE_SELECTOR,
      approveParams,
      0n,
      CONTROLLER_OPERATION
    ]
  });
  await publicClient.waitForTransactionReceipt({ hash: approveHash });

  const seedParams = encodeAbiParameters(
    parseAbiParameters("address, address, uint256, uint160, int24, int24"),
    [manifest.auction, manifest.auctionToken, lpTokens, 1n << 96n, -600, 600]
  );
  const seedHash = await ownerWallet.writeContract({
    address: manifest.vault,
    abi: basicAccountAbi,
    functionName: "executeWithTimeLock",
    args: [
      manifest.liquidityAdapter,
      lpEth,
      SEED_LIQUIDITY_SELECTOR,
      seedParams,
      0n,
      CONTROLLER_OPERATION
    ]
  });
  await publicClient.waitForTransactionReceipt({ hash: seedHash });

  const txCount = await publicClient.readContract({
    address: manifest.vault,
    abi: basicAccountAbi,
    functionName: "getTransactionCount",
    account: accounts.owner.address
  });

  // Demonstrate premature approval blocked by 1-day timelock
  let prematureBlocked = false;
  try {
    await ownerWallet.writeContract({
      address: manifest.vault,
      abi: basicAccountAbi,
      functionName: "approveTimeLockExecution",
      args: [txCount]
    });
  } catch {
    prematureBlocked = true;
  }

  pushActivity({
    kind: "TIMELOCK",
    title: "Staged Uniswap v4 LP Move in 1-Day Bloxchain Queue",
    detail: `Tx #${txCount - 1n} (approve) & Tx #${txCount} (seedLiquidity ${formatEther(lpTokens)} PBID + 1 ETH). Premature settle blocked=${prematureBlocked}`,
    txHash: seedHash,
    txId: txCount.toString(),
    status: "PENDING"
  });

  return {
    approveTxId: (txCount - 1n).toString(),
    seedTxId: txCount.toString(),
    prematureBlocked,
    lpTokens: formatEther(lpTokens)
  };
}

export async function approveUniswapV4Liquidity() {
  const manifest = loadManifest();
  const pendingIds = await publicClient.readContract({
    address: manifest.vault,
    abi: basicAccountAbi,
    functionName: "getPendingTransactions",
    account: accounts.owner.address
  });
  if (pendingIds.length === 0) {
    throw new Error("No pending time-locked Uniswap v4 transactions in queue.");
  }

  await testClient.increaseTime({ seconds: 86405 }); // 1 day + 5s
  await testClient.mine({ blocks: 1 });

  const ownerWallet = walletFor(accounts.owner);
  let lastHash: Hex | undefined;
  for (const txId of pendingIds) {
    const hash = await ownerWallet.writeContract({
      address: manifest.vault,
      abi: basicAccountAbi,
      functionName: "approveTimeLockExecution",
      args: [txId]
    });
    await publicClient.waitForTransactionReceipt({ hash });
    lastHash = hash;
  }

  pushActivity({
    kind: "TIMELOCK",
    title: "Timelock Elapsed -> Uniswap v4 Liquidity Settled",
    detail: `Approved ${pendingIds.length} queued tx(s) after 1-day review period`,
    txHash: lastHash,
    status: "SUCCESS"
  });

  return { approvedTxIds: pendingIds.map((x) => x.toString()), txHash: lastHash };
}
