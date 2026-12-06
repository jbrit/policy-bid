import {
  approveUniswapV4Liquidity,
  executeAllowedBid,
  executeRejectedDirectBypass,
  executeRejectedOverBudgetBid,
  getSystemState,
  graduateAndClaimBatch,
  pollAuctionAndPublishHeartbeat,
  stageUniswapV4Liquidity,
  testHotkeyPayoutGuard
} from "./policybidService.js";

async function main() {
  console.log("=== PolicyBid End-to-End Anvil Lifecycle Demo ===");

  const initial = await getSystemState();
  console.log(`[1] Bloxchain BasicAccount Vault: ${initial.vault.address} (isClone=${initial.vault.isFactoryClone})`);
  console.log(`    ENSv2 Sub-Agent: ${initial.ens.alpha.name} | MCP=${initial.ens.alpha.mcpEndpoint}`);
  console.log(`    ENSIP-25 Verified: ${initial.ens.alpha.ensip25Verified} | ENSIP-28 Vault: ${initial.ens.alpha.ensip28VaultData}`);

  console.log("\n[2] Polling CCALens & publishing ENSv2 strategy.status via Turnstile hot key...");
  const pollRes = await pollAuctionAndPublishHeartbeat();
  console.log(`    Block=${pollRes.blockNumber} | graduated=${pollRes.cca.isGraduated} | tx=${pollRes.txHash}`);

  console.log("\n[3] Testing Turnstile EAC hot key payout guard (expect EACUnauthorizedAccountRoles)...");
  const eacRes = await testHotkeyPayoutGuard();
  console.log(`    Blocked=${eacRes.blocked} | ${eacRes.reason}`);

  console.log("\n[4] Executing policy-compliant submitBid() via GuardController (Allowed Tx, 2 ETH)...");
  const allowedRes = await executeAllowedBid("2");
  console.log(`    txId=${allowedRes.txId} | status=${allowedRes.status} | hash=${allowedRes.txHash}`);

  console.log("\n[5] Executing over-budget submitBid() (4 ETH > 3 ETH cap -> Rejected Tx)...");
  const rejectedRes = await executeRejectedOverBudgetBid("4");
  console.log(`    txId=${rejectedRes.txId} | status=${rejectedRes.status} | reason=${rejectedRes.reason}`);

  console.log("\n[6] Attempting direct CCA.submitBid() bypass (blocked by GuardController)...");
  const bypassRes = await executeRejectedDirectBypass();
  console.log(`    Blocked=${bypassRes.blocked} | ${bypassRes.reason}`);

  console.log("\n[7] Advancing to graduation and executing claimTokensBatch()...");
  const claimRes = await graduateAndClaimBatch();
  console.log(`    isGraduated=${claimRes.isGraduated} | claimed=${claimRes.claimedTokens} PBID | hash=${claimRes.txHash}`);

  console.log("\n[8] Staging sensitive Uniswap v4 LP move into Bloxchain 1-day timelock queue...");
  const stageRes = await stageUniswapV4Liquidity();
  console.log(`    Queued Tx #${stageRes.seedTxId} (${stageRes.lpTokens} PBID + 1 ETH) | prematureBlocked=${stageRes.prematureBlocked}`);

  console.log("\n[9] Advancing 1 day past timelock & settling Uniswap v4 LP position...");
  const approveRes = await approveUniswapV4Liquidity();
  console.log(`    Settled Tx IDs: ${approveRes.approvedTxIds.join(", ")} | hash=${approveRes.txHash}`);

  const finalState = await getSystemState();
  console.log(`\n=== Final Vault State: ${finalState.vault.ethBalance} ETH | ${finalState.vault.tokenBalance} PBID | LP Positions=${finalState.liquidityPositions.length} ===`);
}

main().catch((err) => {
  console.error(err);
  process.exit(1);
});
