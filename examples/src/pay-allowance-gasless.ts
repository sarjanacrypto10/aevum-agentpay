/**
 * Sign a gasless allowance payment (EIP-3009) and hand it to the web relayer.
 *
 *   RPC_URL=... ALLOWANCE_ADDRESS=... OWNER_KEY=... GRANT_ID=0 ORDER_ID=0x... AMOUNT=5000000 \
 *     pnpm example pay-allowance-gasless
 *
 * The owner signs off-chain (no gas, no tQDAY). The relayer at RELAY_URL (default
 * http://127.0.0.1:3000/api/relay-allowance) validates the invoice on-chain, simulates,
 * and submits payInvoiceWithAuthorization. The signed nonce is bound to (grantId, orderId),
 * so it cannot be replayed for another invoice or grant.
 *
 * OWNER_KEY must be a throwaway TEST wallet — never a wallet that holds real funds.
 */
import { createPublicClient, http } from "viem";
import { privateKeyToAccount } from "viem/accounts";
import { allowanceAbi, allowanceTypedData, authorizationWindow } from "@aevum-kit/aevum";
import { connect, required, requiredAddress, requiredKey } from "./env";

async function main() {
  const { client, chain, rpcUrl } = await connect();
  const allowance = requiredAddress("ALLOWANCE_ADDRESS");
  const owner = privateKeyToAccount(requiredKey("OWNER_KEY"));
  const grantId = BigInt(required("GRANT_ID"));
  const orderId = required("ORDER_ID") as `0x${string}`;
  const amount = BigInt(required("AMOUNT"));
  const relayUrl = process.env.RELAY_URL ?? "http://127.0.0.1:3000/api/relay-allowance";

  const token = await client.readContract({ address: allowance, abi: allowanceAbi, functionName: "token" });
  const invoice = await client.readContract({
    address: allowance, abi: allowanceAbi, functionName: "invoiceOf", args: [grantId, orderId],
  });
  if (invoice.paid) {
    console.log(`grant ${grantId} ${orderId}: already paid, nothing to sign`);
    return;
  }
  if (invoice.amount !== amount) {
    throw new Error(`AMOUNT mismatch: invoice is ${invoice.amount}, you passed ${amount}`);
  }
  const nonce = await client.readContract({
    address: allowance, abi: allowanceAbi, functionName: "authorizationNonce", args: [grantId, orderId],
  });
  const { validAfter, validBefore } = authorizationWindow(600);
  const signature = await owner.signTypedData(
    allowanceTypedData(chain.id, token, {
      from: owner.address,
      to: allowance,
      value: amount,
      validAfter,
      validBefore,
      nonce,
    }),
  );
  console.log(`owner ${owner.address} signed EIP-3009 for grant ${grantId} ${orderId} (${amount} base units, nonce ${nonce})`);
  const res = await fetch(relayUrl, {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify({
      chainId: chain.id,
      grantId: grantId.toString(),
      orderId,
      from: owner.address,
      validAfter: validAfter.toString(),
      validBefore: validBefore.toString(),
      signature,
    }),
  });
  const body = await res.text();
  console.log(`relay response: ${res.status} ${body}`);
  if (!res.ok) process.exit(1);
  // Prove the payment landed, not just that the relay accepted it.
  const probe = createPublicClient({ transport: http(rpcUrl) });
  for (let i = 0; i < 10; i++) {
    const after = await probe.readContract({
      address: allowance, abi: allowanceAbi, functionName: "invoiceOf", args: [grantId, orderId],
    });
    if (after.paid) {
      console.log(`invoice paid on-chain: ${after.paid}`);
      return;
    }
    await new Promise((r) => setTimeout(r, 1000));
  }
  console.log("warning: relay accepted but invoice not paid after 10s — check the relayer log");
}

main().catch((e: unknown) => {
  console.error(e instanceof Error ? e.message : e);
  process.exit(1);
});
