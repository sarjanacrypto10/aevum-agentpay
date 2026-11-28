# AgentPay — demo script (10 minutes)

What this shows: an owner gives an AI agent a **scoped, capped, expiring allowance** to pay
tUSD8 invoices on Aevum testnet; the agent pays an invoice by itself; the owner also pays one
invoice gaslessly (sign, no gas); then the owner revokes the grant and every later payment fails.
Every step is on-chain and visible on the explorer.

## 0. Setup (once)

```bash
git clone <this repo> && cd agentpay
make install
make check          # build + Shanghai check + 37/37 unit tests (26 allowance, 11 checkout)
```

Expected: `Ran 6 test suites ... 37 tests passed, 0 failed`.

## 1. The full flow, automated (2 minutes)

```bash
make anvil                                  # terminal 1
./scripts/e2e-anvil.sh                      # terminal 2
```

Expected output (addresses are deterministic on a fresh anvil):

```
== payee balance after: 5000000 [5e6]  (expect 5000000)
== owner balance: 995000000 [995e6]  (expect 995000000)
== grant spent: 5000000 [5e6]  (expect 5000000)
== invoice paid: true  (expect true)
```

What happened: owner approved exactly the total cap (25 tUSD8), created a grant for the agent
(per-payment cap 10, total cap 25, 7-day expiry, payee whitelisted), registered a 5 tUSD8 invoice,
and the agent paid it. Owner kept 995 of 1,000 MockUSD8.

## 2. The agent loop pays by itself (1 minute)

```bash
./scripts/e2e-agent.sh
```

Expected:

```
Agent 0x7099…C8 watching AgentAllowance 0x9fE4…e0 on chain 31337 (Local (anvil))
grant 0 0x5516…: PAID 5 to 0x3C44…BC — success tx 0xcdfe…
payee balance after agent: 5000000 [5e6]  (expect 5000000)
```

The agent watched `InvoiceCreated` events, checked the grant was still active, and paid the
unpaid invoice. It could not pay more: the contract caps it at 10 per payment / 25 total.

## 3. Gasless payment through the web relayer (2 minutes)

```bash
./scripts/e2e-gasless.sh
```

Expected:

```
relay status: {"enabled":true,"relayer":"0x15d3…","chainId":31337}
allowance page: 200
relay response: 200 {"hash":"0x…"}
payee balance: 5000000 [5e6]  (expect 5000000)
invoice paid: true
```

The owner signed an EIP-3009 authorization off-chain (no tQDAY, no gas) and the relayer
submitted it. The signed nonce is bound to `(grantId, orderId)` — it cannot be replayed for
another invoice.

## 4. The web UI (5 minutes)

```bash
make anvil
make deploy-allowance-local     # note the AgentAllowance address
cp web/.env.example web/.env.local
# NEXT_PUBLIC_NETWORKS=local
# NEXT_PUBLIC_ALLOWANCE_LOCAL=<address>
# RELAYER_PRIVATE_KEY=<an anvil test key>   # optional: enables the gasless button
make dev                        # http://localhost:3000/allowance
```

In the UI, with a wallet connected (anvil account 0 = the owner):

1. **Create grant** — agent = anvil account 1, per-payment cap 10, total cap 25, expiry 7 days,
   payee = anvil account 2. The form asks for one approval of exactly 25 tUSD8 — never
   unlimited. The new grant appears in "Your grants".
2. **Register invoice** — grant 0, order id any text (e.g. `INV-001`), payee = account 2,
   amount 5, memo "demo invoice". It appears under the grant as "Unpaid".
3. **Pay as agent** — switch the wallet to account 1 and press "Pay as agent". The payee
   receives 5 tUSD8; the grant's spent becomes 5 / 25.
4. **Sign & pay gasless** — switch back to account 0 and press it: sign the EIP-3009 message,
   the relayer submits it, the invoice flips to "Paid".
5. **Try to break it** — register an invoice for a non-whitelisted payee, or for 50 tUSD8
   (over the 10 cap), or pay the same invoice twice: each transaction reverts with a named
   error (`PayeeNotWhitelisted`, `ExceedsPerPaymentCap`, `InvoiceAlreadyPaid`).
6. **Revoke** — press "Revoke grant". The grant shows "Revoked" and every further payment
   reverts (`GrantAlreadyRevoked`).

The **Activity** page lists every `GrantCreated`, `InvoiceCreated`, `InvoicePaid` and
`GrantRevoked` event with links to the explorer and the transaction hash.

## 5. On Aevum testnet (once the RPC + faucet are available)

Same flow, against chain 44005 with real tUSD8:

```bash
make deploy-allowance-aevum ACCOUNT=agentpay-deployer   # needs tQDAY for gas
# set NEXT_PUBLIC_ALLOWANCE_AEVUM in web/.env.local, add aevum to NEXT_PUBLIC_NETWORKS
make dev   # switch the wallet to Aevum testnet in the header
```

Then run steps 1–6 above in the UI. Check each transaction on
https://explorer-test.qday.info and the deployed contract address in the repo README.
