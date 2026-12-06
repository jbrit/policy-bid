import http from "node:http";
import { loadManifest } from "./config.js";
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

const PORT = Number(process.env.AGENT_PORT ?? 3001);

const MCP_TOOLS = [
  {
    name: "poll_cca_state",
    description:
      "Poll live Uniswap CCA v2.1.0 auction state via CCALens and publish ENSv2 strategy.status using Turnstile hot key.",
    inputSchema: { type: "object", properties: {} }
  },
  {
    name: "submit_policy_bid",
    description:
      "Sign and execute a policy-compliant submitGuardedBid() through Bloxchain BasicAccount GuardController.",
    inputSchema: {
      type: "object",
      properties: {
        amountEth: { type: "string", description: "Bid amount in ETH (default '2')" }
      }
    }
  },
  {
    name: "test_overbudget_bid",
    description:
      "Attempt an over-budget bid to demonstrate GuardController + PolicyBidPolicyGuard blocking unauthorized treasury spend.",
    inputSchema: {
      type: "object",
      properties: {
        amountEth: { type: "string", description: "Over-budget bid amount in ETH (default '4')" }
      }
    }
  },
  {
    name: "test_hotkey_payout_guard",
    description:
      "Demonstrate ENSv2 Enhanced Access Control reverting with EACUnauthorizedAccountRoles when hot key tries changing payout addr.",
    inputSchema: { type: "object", properties: {} }
  },
  {
    name: "claim_graduated_tokens",
    description: "Wait/advance to graduation, verify isGraduated(), and run claimTokensBatch().",
    inputSchema: { type: "object", properties: {} }
  },
  {
    name: "stage_v4_liquidity",
    description:
      "Stage sensitive post-auction Uniswap v4 liquidity seeding into Bloxchain's 1-90 day time-locked approval queue.",
    inputSchema: { type: "object", properties: {} }
  },
  {
    name: "approve_v4_liquidity",
    description: "Settle queued Uniswap v4 liquidity transactions once the Bloxchain timelock expires.",
    inputSchema: { type: "object", properties: {} }
  }
];

async function readJsonBody(req: http.IncomingMessage): Promise<Record<string, unknown>> {
  const chunks: Buffer[] = [];
  for await (const chunk of req) chunks.push(chunk as Buffer);
  if (chunks.length === 0) return {};
  return JSON.parse(Buffer.concat(chunks).toString("utf-8")) as Record<string, unknown>;
}

function sendJson(res: http.ServerResponse, status: number, payload: unknown) {
  res.writeHead(status, {
    "Content-Type": "application/json",
    "Access-Control-Allow-Origin": "*",
    "Access-Control-Allow-Methods": "GET, POST, OPTIONS",
    "Access-Control-Allow-Headers": "Content-Type"
  });
  res.end(JSON.stringify(payload, null, 2));
}

async function handleMcpRpc(body: Record<string, unknown>) {
  const id = body.id ?? null;
  const method = body.method as string;
  const params = (body.params ?? {}) as Record<string, unknown>;

  if (method === "initialize") {
    return {
      jsonrpc: "2.0",
      id,
      result: {
        protocolVersion: "2024-11-05",
        serverInfo: { name: "policybid-mcp-agent", version: "1.0.0" },
        capabilities: { tools: {} }
      }
    };
  }
  if (method === "tools/list") {
    return { jsonrpc: "2.0", id, result: { tools: MCP_TOOLS } };
  }
  if (method === "tools/call") {
    const toolName = params.name as string;
    const args = (params.arguments ?? {}) as Record<string, unknown>;
    let toolResult: unknown;
    switch (toolName) {
      case "poll_cca_state":
        toolResult = await pollAuctionAndPublishHeartbeat();
        break;
      case "submit_policy_bid":
        toolResult = await executeAllowedBid(String(args.amountEth ?? "2"));
        break;
      case "test_overbudget_bid":
        toolResult = await executeRejectedOverBudgetBid(String(args.amountEth ?? "4"));
        break;
      case "test_hotkey_payout_guard":
        toolResult = await testHotkeyPayoutGuard();
        break;
      case "claim_graduated_tokens":
        toolResult = await graduateAndClaimBatch();
        break;
      case "stage_v4_liquidity":
        toolResult = await stageUniswapV4Liquidity();
        break;
      case "approve_v4_liquidity":
        toolResult = await approveUniswapV4Liquidity();
        break;
      default:
        return {
          jsonrpc: "2.0",
          id,
          error: { code: -32601, message: `Unknown MCP tool: ${toolName}` }
        };
    }
    return {
      jsonrpc: "2.0",
      id,
      result: {
        content: [{ type: "text", text: JSON.stringify(toolResult, null, 2) }]
      }
    };
  }
  return {
    jsonrpc: "2.0",
    id,
    error: { code: -32601, message: `Unsupported MCP method: ${method}` }
  };
}

const server = http.createServer(async (req, res) => {
  if (req.method === "OPTIONS") {
    res.writeHead(204, {
      "Access-Control-Allow-Origin": "*",
      "Access-Control-Allow-Methods": "GET, POST, OPTIONS",
      "Access-Control-Allow-Headers": "Content-Type"
    });
    res.end();
    return;
  }

  try {
    const url = req.url ?? "/";
    if (req.method === "GET" && url === "/health") {
      return sendJson(res, 200, { ok: true, service: "policybid-mcp-agent" });
    }
    if (req.method === "GET" && url === "/agents/alpha.json") {
      const m = loadManifest();
      return sendJson(res, 200, {
        type: "https://eips.ethereum.org/EIPS/eip-8004#registration-v1",
        name: "alpha.policybid.eth",
        description:
          "Autonomous CCA v2.1.0 treasury bidding sub-agent behind Bloxchain BasicAccount + GuardController.",
        ens: "alpha.policybid.eth",
        vault: m.vault,
        services: [{ name: "MCP", endpoint: `http://localhost:${PORT}/mcp`, version: "2024-11-05" }]
      });
    }
    if (req.method === "GET" && url === "/agents/beta.json") {
      const m = loadManifest();
      return sendJson(res, 200, {
        type: "https://eips.ethereum.org/EIPS/eip-8004#registration-v1",
        name: "beta.policybid.eth",
        description:
          "Post-auction Uniswap v4 liquidity coordinator staged behind Bloxchain 1-90 day timelock.",
        ens: "beta.policybid.eth",
        vault: m.vault,
        services: [{ name: "MCP", endpoint: `http://localhost:${PORT}/mcp`, version: "2024-11-05" }]
      });
    }
    if (req.method === "GET" && url === "/api/state") {
      return sendJson(res, 200, await getSystemState());
    }
    if (req.method === "POST" && url === "/mcp") {
      const body = await readJsonBody(req);
      return sendJson(res, 200, await handleMcpRpc(body));
    }
    if (req.method === "POST" && url.startsWith("/api/action/")) {
      const body = await readJsonBody(req);
      const action = url.replace("/api/action/", "");
      if (action === "poll") return sendJson(res, 200, await pollAuctionAndPublishHeartbeat());
      if (action === "bid-allowed")
        return sendJson(res, 200, await executeAllowedBid(String(body.amountEth ?? "2")));
      if (action === "bid-rejected")
        return sendJson(res, 200, await executeRejectedOverBudgetBid(String(body.amountEth ?? "4")));
      if (action === "bypass-rejected")
        return sendJson(res, 200, await executeRejectedDirectBypass());
      if (action === "hotkey-payout-blocked")
        return sendJson(res, 200, await testHotkeyPayoutGuard());
      if (action === "graduate-and-claim")
        return sendJson(res, 200, await graduateAndClaimBatch());
      if (action === "stage-v4-lp") return sendJson(res, 200, await stageUniswapV4Liquidity());
      if (action === "approve-v4-lp") return sendJson(res, 200, await approveUniswapV4Liquidity());
      return sendJson(res, 404, { error: `Unknown action: ${action}` });
    }
    sendJson(res, 404, { error: "Not found" });
  } catch (err) {
    const message = err instanceof Error ? err.message : String(err);
    sendJson(res, 500, { error: message });
  }
});

server.listen(PORT, () => {
  console.log(`PolicyBid MCP & API server listening on http://localhost:${PORT}`);
});
