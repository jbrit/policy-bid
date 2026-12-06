import { useCallback, useEffect, useState } from "react";
import {
  Activity,
  AlertOctagon,
  CheckCircle2,
  Clock,
  Fingerprint,
  Layers,
  Lock,
  Play,
  RefreshCw,
  Shield,
  ShieldAlert,
  TrendingUp
} from "lucide-react";

interface SystemState {
  manifest: {
    vault: string;
    basicFactory: string;
    policyGuard: string;
    auction: string;
    ccaLens: string;
    resolver: string;
    identityRegistry: string;
    liquidityAdapter: string;
    chainId: number;
    startBlock: number;
    endBlock: number;
    claimBlock: number;
  };
  chain: { blockNumber: number; timestamp: number };
  vault: {
    address: string;
    isFactoryClone: boolean;
    ethBalance: string;
    tokenBalance: string;
    timeLockSeconds: number;
    pendingTxIds: string[];
    txHistory: Array<{
      txId: string;
      status: string;
      releaseTime: number;
      target: string;
      valueEth: string;
      selector: string;
      requester: string;
    }>;
  };
  policy: {
    configured: boolean;
    active: boolean;
    maxBidAmountEth: string;
    maxTotalPositionEth: string;
    maxBidPriceQ96: string;
    totalSpentEth: string;
    remainingBudgetEth: string;
    bidIds: string[];
  };
  cca: {
    clearingPrice: string;
    currencyRaised: string;
    totalCleared: string;
    isGraduated: boolean;
    cumulativeMps: number;
    started: boolean;
  };
  ens: {
    alpha: {
      name: string;
      hotKey: string;
      agentContext: string;
      mcpEndpoint: string;
      strategyStatus: string;
      bidQuote: string;
      payoutAddr: string;
      ensip28VaultData: string;
      ensip25Key: string;
      ensip25Verified: boolean;
      erc8004Owner: string;
      erc8004EnsName: string;
    };
    beta: {
      name: string;
      hotKey: string;
      strategyStatus: string;
    };
  };
  liquidityPositions: Array<{
    positionId: string;
    tokenAmount: string;
    currencyAmount: string;
    tickLower: number;
    tickUpper: number;
  }>;
  activityFeed: Array<{
    id: string;
    timestamp: string;
    kind: string;
    title: string;
    detail: string;
    txHash?: string;
    txId?: string;
    status: "SUCCESS" | "BLOCKED" | "PENDING";
  }>;
}

function shortAddr(addr: string) {
  return addr ? `${addr.slice(0, 6)}…${addr.slice(-4)}` : "—";
}

export default function App() {
  const [state, setState] = useState<SystemState | null>(null);
  const [busyAction, setBusyAction] = useState<string | null>(null);
  const [error, setError] = useState<string | null>(null);

  const fetchState = useCallback(async () => {
    try {
      const res = await fetch("/api/state");
      const data = await res.json();
      if (!res.ok) throw new Error(data.error ?? "Failed to load state");
      setState(data as SystemState);
      setError(null);
    } catch (err) {
      setError(err instanceof Error ? err.message : String(err));
    }
  }, []);

  useEffect(() => {
    fetchState();
    const timer = setInterval(fetchState, 4000);
    return () => clearInterval(timer);
  }, [fetchState]);

  const runAction = async (endpoint: string, body: Record<string, unknown> = {}) => {
    setBusyAction(endpoint);
    setError(null);
    try {
      const res = await fetch(`/api/action/${endpoint}`, {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify(body)
      });
      const data = await res.json();
      if (!res.ok) throw new Error(data.error ?? `Action ${endpoint} failed`);
      await fetchState();
    } catch (err) {
      setError(err instanceof Error ? err.message : String(err));
    } finally {
      setBusyAction(null);
    }
  };

  const mpsPct = state ? Math.min(100, Math.round((state.cca.cumulativeMps / 10_000_000) * 100)) : 0;
  const budgetUsedPct = state
    ? Math.min(
        100,
        Math.round(
          (Number(state.policy.totalSpentEth) / Math.max(0.001, Number(state.policy.maxTotalPositionEth))) * 100
        )
      )
    : 0;

  return (
    <div className="app">
      <header className="topbar">
        <div className="brand">
          <div className="brand-icon">
            <Shield size={22} />
          </div>
          <div>
            <h1>PolicyBid Command Center</h1>
            <p>Uniswap CCA v2.1.0 · Bloxchain BasicAccount + GuardController · ENSv2 Turnstile · ERC-8004</p>
          </div>
        </div>

        <div className="status-row">
          <span className="pill ok">
            <Activity size={13} /> Block #{state?.chain.blockNumber ?? "…"}
          </span>
          <span className={`pill ${state?.vault.isFactoryClone ? "ok" : "warn"}`}>
            <Lock size={13} /> BasicFactory Clone: {state?.vault.isFactoryClone ? "Verified" : "…"}
          </span>
          <span className={`pill ${state?.cca.isGraduated ? "ok" : "warn"}`}>
            <TrendingUp size={13} /> isGraduated(): {String(state?.cca.isGraduated ?? false)}
          </span>
          <button className="btn" onClick={fetchState} disabled={busyAction !== null}>
            <RefreshCw size={13} /> Refresh
          </button>
        </div>
      </header>

      {error && <div className="banner-error">{error}</div>}

      <section className="demo-strip">
        <div className="demo-strip-header">
          <span>Interactive On-Chain Demo Controls (Live Anvil)</span>
          <span className="mono">{busyAction ? `Running: ${busyAction}…` : "Ready"}</span>
        </div>
        <div className="btn-row">
          <button
            className="btn primary"
            disabled={busyAction !== null}
            onClick={() => runAction("poll")}
          >
            <Play size={13} /> 1. Poll CCALens & Update ENSv2 Status
          </button>
          <button
            className="btn danger"
            disabled={busyAction !== null}
            onClick={() => runAction("hotkey-payout-blocked")}
          >
            <AlertOctagon size={13} /> 2. Test Hot-Key Payout Hijack (EAC Revert)
          </button>
          <button
            className="btn success"
            disabled={busyAction !== null}
            onClick={() => runAction("bid-allowed", { amountEth: "2" })}
          >
            <CheckCircle2 size={13} /> 3. Compliant submitBid() (2 ETH Allowed)
          </button>
          <button
            className="btn danger"
            disabled={busyAction !== null}
            onClick={() => runAction("bid-rejected", { amountEth: "4" })}
          >
            <ShieldAlert size={13} /> 4. Over-Budget Bid (4 ETH Blocked)
          </button>
          <button
            className="btn danger"
            disabled={busyAction !== null}
            onClick={() => runAction("bypass-rejected")}
          >
            <ShieldAlert size={13} /> 5. Direct CCA Bypass (GuardController Gate)
          </button>
          <button
            className="btn primary"
            disabled={busyAction !== null}
            onClick={() => runAction("graduate-and-claim")}
          >
            <CheckCircle2 size={13} /> 6. Graduate & claimTokensBatch()
          </button>
          <button
            className="btn amber"
            disabled={busyAction !== null}
            onClick={() => runAction("stage-v4-lp")}
          >
            <Clock size={13} /> 7. Stage Uniswap v4 LP (1-Day Queue)
          </button>
          <button
            className="btn success"
            disabled={busyAction !== null}
            onClick={() => runAction("approve-v4-lp")}
          >
            <Layers size={13} /> 8. Advance 1d & Settle v4 LP
          </button>
        </div>
      </section>

      <div className="grid-3">
        {/* Card 1: ENSv2 Turnstile + ERC-8004 */}
        <div className="card">
          <div className="card-title">
            <div className="card-title-left">
              <Fingerprint size={16} color="#22d3ee" />
              <span>ENSv2 Turnstile & ERC-8004</span>
            </div>
            <span className={`pill ${state?.ens.alpha.ensip25Verified ? "ok" : "warn"}`}>
              ENSIP-25 {state?.ens.alpha.ensip25Verified ? "Linked" : "Pending"}
            </span>
          </div>
          <div className="kv-list">
            <div className="kv">
              <span className="k">Sub-Agent Namespace</span>
              <span className="v mono">{state?.ens.alpha.name ?? "alpha.policybid.eth"}</span>
            </div>
            <div className="kv">
              <span className="k">Turnstile Hot Key</span>
              <span className="v mono">{shortAddr(state?.ens.alpha.hotKey ?? "")}</span>
            </div>
            <div className="kv">
              <span className="k">Payout Addr (Cold Lock)</span>
              <span className="v mono">{shortAddr(state?.ens.alpha.payoutAddr ?? "")}</span>
            </div>
            <div className="kv">
              <span className="k">ENSIP-28 Vault Record</span>
              <span className="v mono">{shortAddr(state?.ens.alpha.ensip28VaultData ?? "")}</span>
            </div>
            <div className="kv">
              <span className="k">ENSIP-26 MCP Endpoint</span>
              <span className="v mono">{state?.ens.alpha.mcpEndpoint ?? "…"}</span>
            </div>
            <div className="kv">
              <span className="k">ERC-8004 ensName</span>
              <span className="v mono">{state?.ens.alpha.erc8004EnsName ?? "…"}</span>
            </div>
            <div className="kv">
              <span className="k">strategy.status (Hot)</span>
              <span className="v mono" style={{ color: "#6ee7b7" }}>
                {state?.ens.alpha.strategyStatus ?? "…"}
              </span>
            </div>
            <div className="kv">
              <span className="k">bid.quote (Hot)</span>
              <span className="v mono" style={{ color: "#93c5fd" }}>
                {state?.ens.alpha.bidQuote ?? "…"}
              </span>
            </div>
          </div>
        </div>

        {/* Card 2: Uniswap CCA v2.1.0 + CCALens */}
        <div className="card">
          <div className="card-title">
            <div className="card-title-left">
              <TrendingUp size={16} color="#3b82f6" />
              <span>Uniswap CCA v2.1.0 (CCALens)</span>
            </div>
            <span className={`pill ${state?.cca.isGraduated ? "ok" : "warn"}`}>
              {state?.cca.isGraduated ? "Graduated" : state?.cca.started ? "Live" : "Pre-Start"}
            </span>
          </div>
          <div className="progress-wrap">
            <div className="progress-label">
              <span>Issuance Schedule Cleared (cumulativeMps)</span>
              <span className="mono">{mpsPct}%</span>
            </div>
            <div className="progress-track">
              <div className="progress-fill" style={{ width: `${mpsPct}%` }} />
            </div>
          </div>
          <div className="kv-list">
            <div className="kv">
              <span className="k">Auction Contract</span>
              <span className="v mono">{shortAddr(state?.manifest.auction ?? "")}</span>
            </div>
            <div className="kv">
              <span className="k">Window (start → end → claim)</span>
              <span className="v mono">
                {state?.manifest.startBlock} → {state?.manifest.endBlock} → {state?.manifest.claimBlock}
              </span>
            </div>
            <div className="kv">
              <span className="k">Clearing Price (Q96)</span>
              <span className="v mono">{state?.cca.clearingPrice ?? "0"}</span>
            </div>
            <div className="kv">
              <span className="k">Active Bid IDs</span>
              <span className="v mono">
                {state?.policy.bidIds.length ? state.policy.bidIds.join(", ") : "None"}
              </span>
            </div>
            <div className="kv">
              <span className="k">Vault PBID Claimed</span>
              <span className="v mono" style={{ color: "#6ee7b7" }}>
                {state?.vault.tokenBalance ?? "0"} PBID
              </span>
            </div>
          </div>
        </div>

        {/* Card 3: Bloxchain BasicAccount + GuardController */}
        <div className="card">
          <div className="card-title">
            <div className="card-title-left">
              <Shield size={16} color="#10b981" />
              <span>Bloxchain BasicAccount Policy</span>
            </div>
            <span className="pill ok">Timelock: {Math.round((state?.vault.timeLockSeconds ?? 86400) / 86400)}d (1–90d)</span>
          </div>
          <div className="progress-wrap">
            <div className="progress-label">
              <span>Hard Position Budget Used</span>
              <span className="mono">
                {state?.policy.totalSpentEth ?? "0"} / {state?.policy.maxTotalPositionEth ?? "5"} ETH
              </span>
            </div>
            <div className="progress-track">
              <div className="progress-fill" style={{ width: `${budgetUsedPct}%` }} />
            </div>
          </div>
          <div className="kv-list">
            <div className="kv">
              <span className="k">Governed Vault (BasicAccount)</span>
              <span className="v mono">{shortAddr(state?.vault.address ?? "")}</span>
            </div>
            <div className="kv">
              <span className="k">Vault ETH Balance</span>
              <span className="v mono">{state?.vault.ethBalance ?? "0"} ETH</span>
            </div>
            <div className="kv">
              <span className="k">Max Per-Bid Cap</span>
              <span className="v mono">{state?.policy.maxBidAmountEth ?? "3"} ETH</span>
            </div>
            <div className="kv">
              <span className="k">Remaining Budget</span>
              <span className="v mono">{state?.policy.remainingBudgetEth ?? "5"} ETH</span>
            </div>
            <div className="kv">
              <span className="k">Pending 1-90d Timelock Queue</span>
              <span className="v mono" style={{ color: "#fcd34d" }}>
                {state?.vault.pendingTxIds.length
                  ? `Tx #${state.vault.pendingTxIds.join(", #")}`
                  : "Empty"}
              </span>
            </div>
            <div className="kv">
              <span className="k">Settled Uniswap v4 LPs</span>
              <span className="v mono" style={{ color: "#6ee7b7" }}>
                {state?.liquidityPositions.length ?? 0} Position(s)
              </span>
            </div>
          </div>
        </div>
      </div>

      <div className="grid-2">
        {/* Left: On-chain BasicAccount TxRecord Ledger */}
        <div className="card">
          <div className="card-title">
            <div className="card-title-left">
              <Layers size={16} color="#a855f7" />
              <span>EngineBlox Transaction Ledger (On-Chain)</span>
            </div>
            <span className="mono" style={{ fontSize: 12, color: "#8ea2c8" }}>
              {state?.vault.txHistory.length ?? 0} tx(s)
            </span>
          </div>
          <table>
            <thead>
              <tr>
                <th>TxId</th>
                <th>Status</th>
                <th>Target</th>
                <th>Value</th>
                <th>Selector</th>
              </tr>
            </thead>
            <tbody>
              {(state?.vault.txHistory ?? []).map((tx) => (
                <tr key={tx.txId}>
                  <td className="mono">#{tx.txId}</td>
                  <td>
                    <span
                      className={`pill ${
                        tx.status === "COMPLETED"
                          ? "ok"
                          : tx.status === "PENDING"
                            ? "warn"
                            : "bad"
                      }`}
                    >
                      {tx.status}
                    </span>
                  </td>
                  <td className="mono">{shortAddr(tx.target)}</td>
                  <td className="mono">{tx.valueEth} ETH</td>
                  <td className="mono">{tx.selector}</td>
                </tr>
              ))}
              {(!state || state.vault.txHistory.length === 0) && (
                <tr>
                  <td colSpan={5} style={{ color: "#8ea2c8", textAlign: "center", padding: 20 }}>
                    No executed transactions yet. Run Step 3 or Step 4 above.
                  </td>
                </tr>
              )}
            </tbody>
          </table>
        </div>

        {/* Right: Live Guardrail & Agent Feed */}
        <div className="card">
          <div className="card-title">
            <div className="card-title-left">
              <Activity size={16} color="#22d3ee" />
              <span>Autonomous Agent & Guardrail Event Feed</span>
            </div>
          </div>
          <div className="feed">
            {(state?.activityFeed ?? []).map((item) => (
              <div key={item.id} className={`feed-item ${item.status}`}>
                <div className="feed-head">
                  <span>{item.title}</span>
                  <span className="mono" style={{ fontSize: 11, color: "#8ea2c8" }}>
                    {item.kind}
                  </span>
                </div>
                <div className="feed-detail">{item.detail}</div>
                {item.txHash && (
                  <div className="feed-detail mono" style={{ marginTop: 4 }}>
                    tx: {shortAddr(item.txHash)}
                  </div>
                )}
              </div>
            ))}
            {(!state || state.activityFeed.length === 0) && (
              <div style={{ color: "#8ea2c8", fontSize: 12.5, padding: 12 }}>
                Click any button in the demo bar above to execute live on-chain transactions on Anvil.
              </div>
            )}
          </div>
        </div>
      </div>
    </div>
  );
}
