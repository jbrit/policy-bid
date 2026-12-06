import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";
import {
  createPublicClient,
  createTestClient,
  createWalletClient,
  http,
  type Address,
  type Hex
} from "viem";
import { privateKeyToAccount } from "viem/accounts";
import { foundry } from "viem/chains";

export interface DeploymentManifest {
  basicAccountImpl: Address;
  basicFactory: Address;
  vault: Address;
  policyGuard: Address;
  v4PoolManager: Address;
  liquidityAdapter: Address;
  auctionToken: Address;
  ccaFactory: Address;
  ccaLens: Address;
  auction: Address;
  rootRegistry: Address;
  ethRegistry: Address;
  fleetSubregistry: Address;
  resolver: Address;
  identityRegistry: Address;
  chainId: number;
  startBlock: number;
  endBlock: number;
  claimBlock: number;
  floorPriceQ96: string;
  tickSpacingQ96: string;
  maxBidPriceQ96: string;
  maxBidAmountWei: string;
  maxTotalPositionWei: string;
  alphaNode: Hex;
  betaNode: Hex;
  ensip28Key: string;
  treasuryOwner: Address;
}

const __dirname = path.dirname(fileURLToPath(import.meta.url));
export const REPO_ROOT = path.resolve(__dirname, "../..");
export const DEPLOYMENT_PATH = path.join(REPO_ROOT, "deployments", "local.json");
export const RPC_URL = process.env.RPC_URL ?? "http://127.0.0.1:8545";

// Anvil deterministic accounts #0..#5 (matching DeployPolicyBid.s.sol)
export const KEYS = {
  owner: "0xac0974bec39a17e36ba4a6b4d238ff944bacb478cbed5efcae784d7bf4f2ff80" as Hex,
  broadcaster: "0x59c6995e998f97a5a0044966f0945389dc9e86dae88c7a8412f4603b6b78690d" as Hex,
  recovery: "0x5de4111afa1a4b94908f83103eb1f1706367c2e68ca870fc3fb9a804cdab365a" as Hex,
  alphaHot: "0x7c852118294e51e653712a81e05800f419141751be58f605c371e15141b007a6" as Hex,
  betaHot: "0x47e179ec197488593b187f80a00eb0da91f1b9d0b13f8733639f19c30a34926a" as Hex,
  attacker: "0x8b3a350cf5c34c9194ca85829a2df0ec3153be0318b5e2d3348e872092edffba" as Hex
};

export const accounts = {
  owner: privateKeyToAccount(KEYS.owner),
  broadcaster: privateKeyToAccount(KEYS.broadcaster),
  alphaHot: privateKeyToAccount(KEYS.alphaHot),
  betaHot: privateKeyToAccount(KEYS.betaHot),
  attacker: privateKeyToAccount(KEYS.attacker)
};

export function loadManifest(): DeploymentManifest {
  if (!fs.existsSync(DEPLOYMENT_PATH)) {
    throw new Error(`Deployment manifest not found at ${DEPLOYMENT_PATH}. Run deploy:local first.`);
  }
  return JSON.parse(fs.readFileSync(DEPLOYMENT_PATH, "utf-8")) as DeploymentManifest;
}

export const publicClient = createPublicClient({
  chain: foundry,
  transport: http(RPC_URL)
});

export const testClient = createTestClient({
  chain: foundry,
  mode: "anvil",
  transport: http(RPC_URL)
});

export function walletFor(account: ReturnType<typeof privateKeyToAccount>) {
  return createWalletClient({
    account,
    chain: foundry,
    transport: http(RPC_URL)
  });
}

export function encodeErc7930Address(chainId: number, addr: Address): string {
  const chainBytes = toMinimalBigEndianHex(chainId);
  const lenHex = (chainBytes.length / 2).toString(16).padStart(2, "0");
  return `0x00010000${lenHex}${chainBytes}14${addr.slice(2).toLowerCase()}`;
}

export function ensip25TextKey(chainId: number, registry: Address, agentId: number | bigint): string {
  return `agent-registration[${encodeErc7930Address(chainId, registry)}][${agentId.toString()}]`;
}

function toMinimalBigEndianHex(n: number): string {
  if (n === 0) return "";
  let hex = n.toString(16);
  if (hex.length % 2 === 1) hex = `0${hex}`;
  return hex;
}
