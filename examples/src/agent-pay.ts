/**
 * The agent loop: watch for unpaid invoices under grants this agent serves, and pay them.
 *
 *   pnpm example agent-pay              # one sweep, then exit
 *   POLL_SECONDS=60 pnpm example agent-pay   # keep watching, sweep every minute
 *
 * The agent only ever calls AgentAllowance.payInvoice (it pays the gas). The owner must
 * have approved the allowance contract for the grant's total cap first — that is the
 * owner's decision, made once when the grant was created. The agent cannot pay more than
 * the caps, cannot pay a non-whitelisted payee, cannot pay after expiry, and cannot pay
 * an invoice twice: the contract enforces all of it, so a compromised agent key can only
 * ever spend what the grants already allow.
 */
import { createWalletClient, formatUnits, getAbiItem, http } from "viem";
import { privateKeyToAccount } from "viem/accounts";
import { allowanceAbi, getLogsChunked, txUrl } from "@aevum-kit/aevum";
import { connect, requiredAddress, requiredKey } from "./env";

const { client, chain, rpcUrl } = await connect();
const allowance = requiredAddress("ALLOWANCE_ADDRESS");
const agent = privateKeyToAccount(requiredKey("AGENT_KEY"));
const wallet = createWalletClient({ account: agent, chain, transport: http(rpcUrl) });
const pollSeconds = Number(process.env.POLL_SECONDS ?? 0);

const token = await client.readContract({ address: allowance, abi: allowanceAbi, functionName: "token" });
const decimals = await client.readContract({
  address: token,
  abi: [{ type: "function", name: "decimals", inputs: [], outputs: [{ type: "uint8" }], stateMutability: "view" }],
  functionName: "decimals",
});

async function sweep() {
  const next = await client.readContract({ address: allowance, abi: allowanceAbi, functionName: "nextGrantId" });
  let paid = 0;
  for (let grantId = 0n; grantId < next; grantId++) {
    const grant = await client.readContract({
      address: allowance, abi: allowanceAbi, functionName: "grantOf", args: [grantId],
    });
    if (grant.agent.toLowerCase() !== agent.address.toLowerCase()) continue;
    if (grant.revoked || Date.now() / 1000 >= Number(grant.expiresAt)) continue;
    // Unpaid invoices under this grant, from InvoiceCreated events (the audit trail).
    const head = await client.getBlockNumber();
    const from = head > 20_000n ? head - 20_000n + 1n : 0n;
    const created = await getLogsChunked(client, {
      address: allowance,
      event: getAbiItem({ abi: allowanceAbi, name: "InvoiceCreated" }),
      args: { grantId },
      fromBlock: from,
      toBlock: head,
    });
    for (const log of created) {
      const orderId = log.args.orderId!;
      const invoice = await client.readContract({
        address: allowance, abi: allowanceAbi, functionName: "invoiceOf", args: [grantId, orderId],
      });
      if (invoice.paid) continue;
      if (grant.spent + invoice.amount > grant.totalCap) {
        console.log(`grant ${grantId} ${orderId}: SKIP ${formatUnits(invoice.amount, decimals)} — would exceed total cap`);
        continue;
      }
      const call = {
        account: agent,
        address: allowance,
        abi: allowanceAbi,
        functionName: "payInvoice",
        args: [grantId, orderId],
      } as const;
      await client.simulateContract(call);
      const hash = await wallet.writeContract({ ...call, type: "legacy" });
      const receipt = await client.waitForTransactionReceipt({ hash });
      console.log(
        `grant ${grantId} ${orderId}: PAID ${formatUnits(invoice.amount, decimals)} to ${invoice.payee} — ${receipt.status} ${chain.id === 44005 ? txUrl(hash) : `tx ${hash}`}`,
      );
      paid++;
    }
  }
  return paid;
}

console.log(`Agent ${agent.address} watching AgentAllowance ${allowance} on chain ${chain.id} (${chain.name})`);
if (pollSeconds > 0) {
  for (;;) {
    const n = await sweep().catch((e: unknown) => {
      console.error("sweep failed:", e instanceof Error ? e.message : e);
      return 0;
    });
    console.log(`sweep done, paid ${n} invoice(s); next sweep in ${pollSeconds}s`);
    await new Promise((r) => setTimeout(r, pollSeconds * 1000));
  }
} else {
  const n = await sweep();
  console.log(`done, paid ${n} invoice(s)`);
}
