"use client";

import {
  allowanceAbi,
  allowanceTypedData,
  authorizationWindow,
  erc20Abi,
  getLogsChunked,
  TUSD8_ADDRESS,
  txUrl,
} from "@aevum-kit/aevum";
import { useQuery } from "@tanstack/react-query";
import Link from "next/link";
import { useState } from "react";
import { formatUnits, getAbiItem, isAddress, parseUnits, type Address, type Hash, type Hex, type PublicClient } from "viem";
import { useAccount, useConfig, usePublicClient, useReadContract } from "wagmi";
import { readContract, signTypedData, simulateContract, waitForTransactionReceipt, writeContract } from "wagmi/actions";
import { useNetwork } from "@/lib/network";
import { explain } from "@/lib/errors";
import { newOrderId, orderLabel, short } from "@/lib/order";

type Phase = "idle" | "working" | "done" | "error";

interface GrantView {
  id: bigint;
  owner: Address;
  agent: Address;
  perPaymentCap: bigint;
  totalCap: bigint;
  spent: bigint;
  expiresAt: bigint;
  revoked: boolean;
  active: boolean;
  remaining: bigint;
  payees: Address[];
}

interface InvoiceView {
  grantId: bigint;
  orderId: Hex;
  payee: Address;
  amount: bigint;
  memo: string;
  paid: boolean;
  paidBy: Address | null;
  txHash: Hash | null;
  blockNumber: bigint | null;
}

const fmt = (v: bigint, decimals: number) => (Number(v) / 10 ** decimals).toFixed(2);
const expiryLabel = (expiresAt: bigint) => {
  const s = Number(expiresAt) - Math.floor(Date.now() / 1000);
  if (s <= 0) return "expired";
  const d = Math.floor(s / 86400);
  const h = Math.floor((s % 86400) / 3600);
  return d > 0 ? `in ${d}d ${h}h` : `in ${h}h ${Math.floor((s % 3600) / 60)}m`;
};

export default function AllowancePage() {
  const { net } = useNetwork();
  const appChain = net.chain;
  const allowanceAddress = net.allowance;
  const hasExplorer = net.hasExplorer;
  const config = useConfig();
  const client = usePublicClient({ chainId: appChain.id }) as PublicClient | undefined;
  const { address, isConnected, chainId } = useAccount();
  const onChain = isConnected && chainId === appChain.id;

  const tokenRes = useReadContract({
    address: allowanceAddress,
    abi: allowanceAbi,
    functionName: "token",
    chainId: appChain.id,
    query: { enabled: Boolean(allowanceAddress) },
  });
  const tokenAddress: Address | undefined = tokenRes.data ?? (net.key === "local" ? undefined : TUSD8_ADDRESS);
  const tokenMeta = useReadContract({
    address: tokenAddress,
    abi: erc20Abi,
    functionName: "decimals",
    chainId: appChain.id,
    query: { enabled: Boolean(tokenAddress) },
  });
  const decimals = (tokenMeta.data as number | undefined) ?? 6;

  const [busy, setBusy] = useState<string | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [lastTx, setLastTx] = useState<Hash | null>(null);

  const relay = useQuery({
    queryKey: ["relay-allowance-status", appChain.id],
    queryFn: async () => (await fetch(`/api/relay-allowance?chainId=${appChain.id}`)).json() as Promise<{ enabled: boolean; relayer: string | null }>,
  });
  const gaslessAvailable = relay.data?.enabled ?? false;

  // ---------- grants ----------
  const grants = useQuery({
    queryKey: ["allowance-grants", appChain.id, allowanceAddress],
    enabled: Boolean(client && allowanceAddress),
    queryFn: async (): Promise<GrantView[]> => {
      const n = await readContract(config, {
        address: allowanceAddress!, abi: allowanceAbi, functionName: "nextGrantId", chainId: appChain.id,
      });
      const out: GrantView[] = [];
      for (let i = 0n; i < n; i++) {
        const [g, active, remaining, payees] = await Promise.all([
          readContract(config, { address: allowanceAddress!, abi: allowanceAbi, functionName: "grantOf", args: [i], chainId: appChain.id }),
          readContract(config, { address: allowanceAddress!, abi: allowanceAbi, functionName: "isActive", args: [i], chainId: appChain.id }),
          readContract(config, { address: allowanceAddress!, abi: allowanceAbi, functionName: "remaining", args: [i], chainId: appChain.id }),
          readContract(config, { address: allowanceAddress!, abi: allowanceAbi, functionName: "grantPayees", args: [i], chainId: appChain.id }),
        ]);
        out.push({
          id: i,
          owner: g.owner, agent: g.agent,
          perPaymentCap: g.perPaymentCap, totalCap: g.totalCap, spent: g.spent,
          expiresAt: g.expiresAt, revoked: g.revoked,
          active, remaining, payees: [...payees],
        });
      }
      return out.reverse();
    },
  });

  // ---------- invoices (from events, ground-truthed by invoiceOf) ----------
  const invoices = useQuery({
    queryKey: ["allowance-invoices", appChain.id, allowanceAddress],
    enabled: Boolean(client && allowanceAddress),
    queryFn: async (): Promise<InvoiceView[]> => {
      const head = await client!.getBlockNumber();
      const from = head > 20_000n ? head - 20_000n + 1n : 0n;
      if (net.deployBlock !== undefined && net.deployBlock > from) {
        // deployBlock is shared with Checkout; allowance may be newer, so keep the window.
      }
      const created = await getLogsChunked(client!, {
        address: allowanceAddress!,
        event: getAbiItem({ abi: allowanceAbi, name: "InvoiceCreated" }),
        fromBlock: from, toBlock: head,
      });
      const paidLogs = await getLogsChunked(client!, {
        address: allowanceAddress!,
        event: getAbiItem({ abi: allowanceAbi, name: "InvoicePaid" }),
        fromBlock: from, toBlock: head,
      });
      const paidByTx = new Map<string, { tx: Hash; block: bigint }>();
      for (const l of paidLogs) {
        if (l.args.orderId) paidByTx.set(`${l.args.grantId}:${l.args.orderId}`, { tx: l.transactionHash!, block: l.blockNumber! });
      }
      const out: InvoiceView[] = [];
      for (const l of created) {
        const grantId = l.args.grantId!;
        const orderId = l.args.orderId!;
        const inv = await readContract(config, {
          address: allowanceAddress!, abi: allowanceAbi, functionName: "invoiceOf", args: [grantId, orderId], chainId: appChain.id,
        });
        const paid = paidByTx.get(`${grantId}:${orderId}`);
        out.push({
          grantId, orderId,
          payee: l.args.payee!, amount: l.args.amount!, memo: l.args.memo ?? "",
          paid: inv.paid, paidBy: inv.paid ? inv.paidBy : null,
          txHash: paid?.tx ?? l.transactionHash ?? null,
          blockNumber: paid?.block ?? l.blockNumber ?? null,
        });
      }
      return out.reverse();
    },
  });

  const refresh = () => {
    grants.refetch();
    invoices.refetch();
  };

  async function run(label: string, fn: () => Promise<Hash | void>) {
    setBusy(label);
    setError(null);
    setLastTx(null);
    try {
      const hash = await fn();
      if (hash) {
        const receipt = await waitForTransactionReceipt(config, { hash, chainId: appChain.id });
        if (receipt.status !== "success") throw new Error("The transaction reverted on chain.");
        setLastTx(hash);
      }
      refresh();
    } catch (e) {
      setError(explain(e));
    } finally {
      setBusy(null);
    }
  }

  // ---------- create grant form ----------
  const [agentInput, setAgentInput] = useState("");
  const [perCapInput, setPerCapInput] = useState("10");
  const [totalCapInput, setTotalCapInput] = useState("25");
  const [expiryDays, setExpiryDays] = useState("7");
  const [payeesInput, setPayeesInput] = useState("");

  async function onCreateGrant() {
    if (!address || !allowanceAddress || !tokenAddress) return;
    const agent = agentInput.trim() as Address;
    if (!isAddress(agent)) throw new Error("Agent address is not valid.");
    const payees = payeesInput.split(/[\s,]+/).map((s) => s.trim()).filter(Boolean) as Address[];
    if (payees.some((p) => !isAddress(p))) throw new Error("One of the payee addresses is not valid.");
    if (payees.length === 0) throw new Error("Add at least one payee.");
    const perCap = parseUnits(perCapInput || "0", decimals);
    const totalCap = parseUnits(totalCapInput || "0", decimals);
    const expiresAt = BigInt(Math.floor(Date.now() / 1000) + Number(expiryDays || "0") * 86400);
    await run("Creating grant…", async () => {
      // Approve exactly the total cap, never unlimited — same rule as the kit's checkout.
      const allowed = await readContract(config, {
        address: tokenAddress, abi: erc20Abi, functionName: "allowance", args: [address, allowanceAddress], chainId: appChain.id,
      });
      if (allowed < totalCap) {
        const approveHash = await writeContract(config, {
          address: tokenAddress, abi: erc20Abi, functionName: "approve", args: [allowanceAddress, totalCap], chainId: appChain.id,
        });
        await waitForTransactionReceipt(config, { hash: approveHash, chainId: appChain.id });
      }
      const { request } = await simulateContract(config, {
        account: address, address: allowanceAddress, abi: allowanceAbi,
        functionName: "createGrant", args: [agent, perCap, totalCap, expiresAt, payees], chainId: appChain.id,
      });
      return writeContract(config, request);
    });
  }

  // ---------- per-grant invoice form ----------
  const [invPayee, setInvPayee] = useState<Record<string, string>>({});
  const [invAmount, setInvAmount] = useState<Record<string, string>>({});
  const [invMemo, setInvMemo] = useState<Record<string, string>>({});

  async function onCreateInvoice(g: GrantView) {
    if (!address || !allowanceAddress) return;
    const payee = (invPayee[g.id.toString()] ?? g.payees[0] ?? "") as Address;
    if (!isAddress(payee)) throw new Error("Pick a whitelisted payee.");
    const amount = parseUnits(invAmount[g.id.toString()] || "0", decimals);
    const memo = invMemo[g.id.toString()] ?? "";
    const orderId = newOrderId();
    await run("Creating invoice…", async () => {
      const { request } = await simulateContract(config, {
        account: address, address: allowanceAddress, abi: allowanceAbi,
        functionName: "createInvoice", args: [g.id, orderId, payee, amount, memo], chainId: appChain.id,
      });
      return writeContract(config, request);
    });
  }

  async function onPayStandard(inv: InvoiceView) {
    if (!address || !allowanceAddress) return;
    await run("Paying invoice…", async () => {
      const { request } = await simulateContract(config, {
        account: address, address: allowanceAddress, abi: allowanceAbi,
        functionName: "payInvoice", args: [inv.grantId, inv.orderId], chainId: appChain.id,
      });
      return writeContract(config, request);
    });
  }

  async function onPayGasless(inv: InvoiceView, owner: Address) {
    if (!address || !allowanceAddress || !tokenAddress) return;
    await run("Signing gasless payment…", async () => {
      const nonce = await readContract(config, {
        address: allowanceAddress, abi: allowanceAbi, functionName: "authorizationNonce",
        args: [inv.grantId, inv.orderId], chainId: appChain.id,
      });
      const { validAfter, validBefore } = authorizationWindow(600);
      const signature = await signTypedData(config, {
        account: address,
        ...allowanceTypedData(appChain.id, tokenAddress, {
          from: owner, to: allowanceAddress, value: inv.amount, validAfter, validBefore, nonce,
        }),
      });
      const res = await fetch("/api/relay-allowance", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({
          chainId: appChain.id,
          grantId: inv.grantId.toString(),
          orderId: inv.orderId,
          from: owner,
          validAfter: validAfter.toString(),
          validBefore: validBefore.toString(),
          signature,
        }),
      });
      const data = (await res.json()) as { hash?: Hash; error?: string };
      if (!res.ok || !data.hash) throw new Error(data.error ?? "The relayer didn't accept the payment.");
      setLastTx(data.hash);
      await waitForTransactionReceipt(config, { hash: data.hash, chainId: appChain.id });
    });
  }

  async function onRevoke(g: GrantView) {
    if (!address || !allowanceAddress) return;
    await run("Revoking grant…", async () => {
      const { request } = await simulateContract(config, {
        account: address, address: allowanceAddress, abi: allowanceAbi,
        functionName: "revokeGrant", args: [g.id], chainId: appChain.id,
      });
      return writeContract(config, request);
    });
  }

  async function onAddPayee(g: GrantView, payee: string) {
    if (!address || !allowanceAddress) return;
    if (!isAddress(payee)) throw new Error("That payee address is not valid.");
    await run("Adding payee…", async () => {
      const { request } = await simulateContract(config, {
        account: address, address: allowanceAddress, abi: allowanceAbi,
        functionName: "addPayee", args: [g.id, payee as Address], chainId: appChain.id,
      });
      return writeContract(config, request);
    });
  }

  const ctaDisabled = !onChain || !allowanceAddress || Boolean(busy);

  return (
    <main className="shell">
      <div className="page-head">
        <div>
          <p className="eyebrow">AgentPay · AgentAllowance.sol</p>
          <h1>Let your agent pay — inside a scope you set</h1>
          <p className="lede">
            Grant an AI agent a scoped allowance to pay your tUSD8 invoices: a per-payment cap, a total cap,
            an expiry time and a payee whitelist. The agent can only pay what you registered, to whom you
            allowed, before expiry — and you can revoke any time. Every step is an on-chain event.
          </p>
        </div>
      </div>

      {!allowanceAddress ? (
        <div className="card empty">
          No AgentAllowance configured for {net.label}. Set <code>NEXT_PUBLIC_ALLOWANCE_{net.key.toUpperCase()}</code> in{" "}
          <code>web/.env.local</code> (printed by <code>make deploy-allowance-{net.key}</code>).
        </div>
      ) : (
        <>
          {error && (
            <div className="notice bad" role="alert" style={{ marginBottom: 16 }}>
              <strong>That didn&apos;t go through</strong>
              <span>{error}</span>
            </div>
          )}
          {lastTx && (
            <div className="notice good" role="status" style={{ marginBottom: 16 }}>
              <strong>Confirmed on chain</strong>
              <span>
                {hasExplorer ? (
                  <a href={txUrl(lastTx)} target="_blank" rel="noreferrer">
                    View transaction
                  </a>
                ) : (
                  <span className="mono">{lastTx}</span>
                )}
              </span>
            </div>
          )}

          <div className="row">
            <section className="card stack" aria-label="Create grant" style={{ flex: "1 1 340px" }}>
              <h2>Create a grant</h2>
              <p className="fine">
                You are the owner. The agent you name may pay invoices under this grant — nothing else.
                Creating a grant first approves exactly the total cap (never unlimited).
              </p>
              <label className="field">
                <span>Agent address</span>
                <input value={agentInput} onChange={(e) => setAgentInput(e.target.value)} placeholder="0x…" spellCheck={false} />
              </label>
              <div style={{ display: "flex", gap: 12 }}>
                <label className="field" style={{ flex: 1 }}>
                  <span>Per-payment cap (tUSD8)</span>
                  <input value={perCapInput} onChange={(e) => setPerCapInput(e.target.value)} inputMode="decimal" />
                </label>
                <label className="field" style={{ flex: 1 }}>
                  <span>Total cap (tUSD8)</span>
                  <input value={totalCapInput} onChange={(e) => setTotalCapInput(e.target.value)} inputMode="decimal" />
                </label>
                <label className="field" style={{ flex: 1 }}>
                  <span>Expires in (days)</span>
                  <input value={expiryDays} onChange={(e) => setExpiryDays(e.target.value)} inputMode="numeric" />
                </label>
              </div>
              <label className="field">
                <span>Payees (whitelist, comma-separated)</span>
                <input value={payeesInput} onChange={(e) => setPayeesInput(e.target.value)} placeholder="0x…, 0x…" spellCheck={false} />
              </label>
              <button type="button" className="btn big block" disabled={ctaDisabled || !isAddress(agentInput.trim())} onClick={() => onCreateGrant().catch((e) => setError(explain(e)))}>
                {busy ?? "Approve cap & create grant"}
              </button>
              <p className="fine">The agent can never pay more than the per-payment cap per invoice, or more than the total cap overall.</p>
            </section>

            <section className="card stack" aria-label="How it works" style={{ flex: "1 1 340px" }}>
              <h2>How it works</h2>
              <ol className="steps">
                <li className="step done">
                  <div className="step-dot">1</div>
                  <div className="step-body">
                    <div className="step-top"><span className="step-title">Owner creates a grant</span></div>
                    <p className="step-who">Agent + caps + expiry + payee whitelist. Approval is for the exact total cap.</p>
                  </div>
                </li>
                <li className="step done">
                  <div className="step-dot">2</div>
                  <div className="step-body">
                    <div className="step-top"><span className="step-title">Owner registers invoices</span></div>
                    <p className="step-who">One order id, one whitelisted payee, one exact amount. The agent cannot invent an invoice.</p>
                  </div>
                </li>
                <li className="step done">
                  <div className="step-dot">3</div>
                  <div className="step-body">
                    <div className="step-top"><span className="step-title">Agent pays</span></div>
                    <p className="step-who">Standard: the agent calls payInvoice and pays gas. Gasless: the owner signs EIP-3009 once and a relayer submits it — the owner needs no tQDAY.</p>
                  </div>
                </li>
                <li className="step done">
                  <div className="step-dot">4</div>
                  <div className="step-body">
                    <div className="step-top"><span className="step-title">Owner stays in control</span></div>
                    <p className="step-who">Revoke any time, remove a payee, let the grant expire. Every grant, invoice and payment is an event you can audit below.</p>
                  </div>
                </li>
              </ol>
              <p className="fine">
                Contract: <span className="mono">{short(allowanceAddress)}</span> on {net.label} · token{" "}
                <span className="mono">{tokenAddress ? short(tokenAddress) : "—"}</span>
              </p>
            </section>
          </div>

          <h2 style={{ margin: "28px 0 12px" }}>Grants</h2>
          {grants.isPending && <p className="empty">Loading grants…</p>}
          {grants.error && <p className="empty">Couldn&apos;t load grants: {(grants.error as Error).message}</p>}
          {grants.data && grants.data.length === 0 && (
            <p className="empty">No grants yet. Create one above — or run the demo script in the README.</p>
          )}
          {grants.data?.map((g) => {
            const isOwner = address?.toLowerCase() === g.owner.toLowerCase();
            const isAgent = address?.toLowerCase() === g.agent.toLowerCase();
            const grantInvoices = invoices.data?.filter((i) => i.grantId === g.id) ?? [];
            return (
              <section key={g.id.toString()} className="card stack" style={{ marginBottom: 16 }} aria-label={`Grant ${g.id}`}>
                <div className="row-between">
                  <h3 style={{ margin: 0 }}>
                    Grant #{g.id.toString()}{" "}
                    <span className="tag" style={{ marginLeft: 8 }}>
                      {g.revoked ? "revoked" : g.active ? "active" : "expired"}
                    </span>
                  </h3>
                  <span className="mono fine">
                    spent {fmt(g.spent, decimals)} / {fmt(g.totalCap, decimals)} tUSD8 · remaining {fmt(g.remaining, decimals)} · expires {expiryLabel(g.expiresAt)}
                  </span>
                </div>
                <dl className="kv" style={{ fontSize: 13 }}>
                  <dt>Owner</dt>
                  <dd className="mono">{short(g.owner)}{isOwner ? " (you)" : ""}</dd>
                  <dt>Agent</dt>
                  <dd className="mono">{short(g.agent)}{isAgent ? " (you)" : ""}</dd>
                  <dt>Per-payment cap</dt>
                  <dd>{fmt(g.perPaymentCap, decimals)} tUSD8</dd>
                  <dt>Payees</dt>
                  <dd className="mono">{g.payees.map((p) => short(p)).join(", ") || "—"}</dd>
                </dl>

                {isOwner && g.active && (
                  <div style={{ display: "flex", gap: 12, flexWrap: "wrap", alignItems: "end" }}>
                    <label className="field" style={{ flex: "1 1 160px" }}>
                      <span>Payee</span>
                      <select
                        value={invPayee[g.id.toString()] ?? g.payees[0] ?? ""}
                        onChange={(e) => setInvPayee({ ...invPayee, [g.id.toString()]: e.target.value })}
                      >
                        {g.payees.map((p) => (
                          <option key={p} value={p}>{short(p)}</option>
                        ))}
                      </select>
                    </label>
                    <label className="field" style={{ flex: "0 1 120px" }}>
                      <span>Amount (tUSD8)</span>
                      <input value={invAmount[g.id.toString()] ?? ""} onChange={(e) => setInvAmount({ ...invAmount, [g.id.toString()]: e.target.value })} inputMode="decimal" placeholder="5" />
                    </label>
                    <label className="field" style={{ flex: "1 1 160px" }}>
                      <span>Memo</span>
                      <input value={invMemo[g.id.toString()] ?? ""} onChange={(e) => setInvMemo({ ...invMemo, [g.id.toString()]: e.target.value })} placeholder="e.g. freelance invoice #42" />
                    </label>
                    <button type="button" className="btn" disabled={ctaDisabled} onClick={() => onCreateInvoice(g)}>
                      {busy ?? "Register invoice"}
                    </button>
                    <button type="button" className="btn secondary" disabled={ctaDisabled} onClick={() => onRevoke(g)}>
                      Revoke grant
                    </button>
                  </div>
                )}

                {grantInvoices.length > 0 && (
                  <div className="table-wrap">
                    <table className="data">
                      <thead>
                        <tr>
                          <th>Invoice</th>
                          <th>Payee</th>
                          <th className="right">Amount</th>
                          <th>Status</th>
                          <th>Pay</th>
                        </tr>
                      </thead>
                      <tbody>
                        {grantInvoices.map((inv) => (
                          <tr key={`${inv.grantId}-${inv.orderId}`}>
                            <td className="mono">{orderLabel(inv.orderId)}{inv.memo ? ` · ${inv.memo}` : ""}</td>
                            <td className="mono">{short(inv.payee)}</td>
                            <td className="right num">{fmt(inv.amount, decimals)} tUSD8</td>
                            <td>{inv.paid ? "Paid" : "Unpaid"}</td>
                            <td style={{ display: "flex", gap: 10, flexWrap: "wrap" }}>
                              {!inv.paid && isAgent && g.active && (
                                <button type="button" className="btn small" disabled={ctaDisabled} onClick={() => onPayStandard(inv)}>
                                  Pay as agent
                                </button>
                              )}
                              {!inv.paid && isOwner && g.active && (
                                <button
                                  type="button"
                                  className="btn small secondary"
                                  disabled={ctaDisabled || !gaslessAvailable}
                                  title={gaslessAvailable ? "Owner signs EIP-3009, relayer submits" : "Gasless is off: set RELAYER_PRIVATE_KEY in web/.env.local"}
                                  onClick={() => onPayGasless(inv, g.owner)}
                                >
                                  Sign & pay gasless
                                </button>
                              )}
                              {inv.paid && inv.txHash && hasExplorer && (
                                <a href={txUrl(inv.txHash)} target="_blank" rel="noreferrer">Tx</a>
                              )}
                              {inv.paid && !hasExplorer && <span className="fine">paid</span>}
                            </td>
                          </tr>
                        ))}
                      </tbody>
                    </table>
                  </div>
                )}
                {grantInvoices.length === 0 && <p className="fine">No invoices under this grant yet.</p>}
              </section>
            );
          })}

          <p className="fine" style={{ marginTop: 8 }}>
            Invoices are read from <code>InvoiceCreated</code> / <code>InvoicePaid</code> events (last 20k blocks) — the same audit trail a judge can read on the explorer.{" "}
            <button type="button" className="btn small secondary" onClick={refresh} disabled={Boolean(busy)}>Refresh</button>
          </p>
          <p className="fine">
            Prefer the command line? <code>pnpm example agent-pay</code> runs the agent loop: it watches for unpaid invoices under grants it serves and pays them.
          </p>
        </>
      )}
    </main>
  );
}
