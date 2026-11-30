# AgentPay — Agent Allowance for Aevum

**Let an AI agent pay your invoices — inside a scope you set, and nothing more.**

AgentPay is an entry for the [Aevum Builder Challenge #1](https://dorahacks.io/hackathon/qday/detail)
(DoraHacks, QDay). It lets a user grant an AI agent a **scoped, capped, expiring allowance** to pay
tUSD8 invoices on the Aevum testnet on their behalf — with the owner able to revoke at any time and
every step recorded as an on-chain event.

**Live deployment:** https://aevum-agentpay-sarjanacrypto10.vercel.app — the web UI is live on
Vercel (production, public, no login wall). Try `/allowance` (grant 0 reads spent 2.0 / 5.0 tUSD8
live from the chain) and `GET /api/relay-allowance` (gasless relay enabled, relayer
`0xd5eBe65AEA26cBb23905678919cA479E18A73Ce7`).

## The problem

AI agents are starting to move money. The usual ways to let one pay for you are both bad:

- **Give it your key** — unlimited power, no expiry, no audit trail. One bug or one prompt
  injection and the wallet is empty.
- **Approve every payment by hand** — safe, but the agent is no longer autonomous; you are the
  bottleneck for every $5 invoice.

AgentPay is the middle ground: the owner defines the scope **once** (who the agent may pay, how
much per payment, how much in total, until when), and the agent executes inside that scope
autonomously. The scope is enforced by a smart contract, not by trusting the agent.

## What it does

1. **Grant** — the owner creates a grant for one agent address: a per-payment cap, a total cap,
   an expiry timestamp, and a whitelist of payees. Creating a grant approves exactly the total
   cap in tUSD8 — never an unlimited approval.
2. **Invoice** — the owner registers invoices: one order id, one whitelisted payee, one exact
   amount, plus a memo. The agent cannot invent an invoice, a payee, or an amount.
3. **Pay** — the agent pays registered invoices, in two modes:
   - **Standard:** the agent calls `payInvoice` and pays gas in tQDAY.
   - **Gasless:** the owner signs an EIP-3009 authorization off-chain; the agent (or any
     relayer) submits `payInvoiceWithAuthorization`. The owner needs no tQDAY at all. The
     signed nonce is bound to `(grantId, orderId)`, so it cannot be replayed for another
     invoice or another grant.
4. **Control** — the owner can add/remove payees and **revoke the grant at any time**. A revoked
   or expired grant can never pay again. Every grant, payee change, invoice, payment and
   revocation emits an event, so the whole allowance is auditable on the explorer.

### Safety properties (enforced by `AgentAllowance.sol`)

| Rule | Enforcement |
| --- | --- |
| Only the named agent pays | `payInvoice` reverts for anyone else (`NotAgent`) |
| Only whitelisted payees | invoice creation and payment both check the whitelist |
| Per-payment cap | invoice amount must be ≤ cap, checked at creation and at payment |
| Total cap | `spent + amount` must be ≤ total cap |
| Expiry | payments after `expiresAt` revert (`GrantExpired`) |
| Revocation | revoked grants revert on every action (`GrantAlreadyRevoked`) |
| No double payment | one payment per order id (`InvoiceAlreadyPaid`) |
| No signature replay | EIP-3009 nonce is bound to `(grantId, orderId)`; the token marks it used |
| No reentrancy | `nonReentrant` on both payment paths; state is updated before token movement |

## Architecture

```
                         ┌────────────────────────────────────────────┐
                         │  Owner (you, in the browser)              │
                         │  creates grant · registers invoices ·     │
                         │  signs gasless authorizations · revokes   │
                         └──────────────┬─────────────────────────────┘
                                        │ approve(totalCap) · createGrant
                                        │ createInvoice · revokeGrant
                                        ▼
┌──────────────┐   payInvoice /   ┌──────────────────────────────────┐
│  Agent loop  │ ───────────────▶ │  AgentAllowance.sol (Aevum 44005)│
│  (examples/  │   payInvoiceWith │  grants · whitelist · invoices   │
│   agent-pay) │   Authorization  │  caps · expiry · revocation      │
└──────────────┘                  │  emits GrantCreated / Invoice-   │
        ▲                         │  Created / InvoicePaid / Revoked │
        │ watches InvoiceCreated  └──────────────┬───────────────────┘
        │ events                                 │ transferFrom(owner → payee)
        │                                        │ or receiveWithAuthorization
        │                         ┌──────────────▼───────────────────┐
        │                         │  tUSD8 0x4565…3483 (6 decimals)  │
        │                         │  EIP-2612 permit · EIP-3009      │
        │                         └──────────────────────────────────┘
        │
┌──────────────┐   POST signature ┌──────────────────────────────────┐
│  Web UI      │ ───────────────▶ │  /api/relay-allowance (relayer)  │
│  /allowance  │   (gasless)      │  validates invoice on-chain,     │
│  Next.js     │                  │  simulates, submits, pays gas    │
└──────────────┘                  └──────────────────────────────────┘
```

Everything settles on Aevum testnet (chain 44005) in tUSD8. No other chain is involved.

## Repository layout

```
contracts/
  src/AgentAllowance.sol      the allowance contract (the entry's core)
  src/Checkout.sol            starter-kit's checkout (kept, untouched)
  src/mocks/MockUSD8.sol      local stand-in for tUSD8 (anvil only)
  test/AgentAllowance.t.sol   26 unit tests (incl. fuzz) — 37 total with Checkout
  test/fork/AgentAllowanceFork.t.sol   fork tests against real tUSD8
  script/DeployAllowance.s.sol        deploy script (anvil / fork / Aevum)
examples/
  src/agent-pay.ts            the agent loop: watch + pay unpaid invoices
  src/pay-allowance-gasless.ts  owner signs EIP-3009 for one invoice; relayer submits it
packages/aevum/src/          shared TS: chain config, ABIs, EIP-3009 helpers, log chunking
web/
  src/app/allowance/         the AgentPay UI (grants, invoices, pay, revoke, activity)
  src/app/api/relay-allowance/  gasless relayer for allowance payments
scripts/
  e2e-anvil.sh               full flow on local anvil (grant → pay → verify)
  e2e-agent.sh               agent loop end-to-end on local anvil
  e2e-gasless.sh             gasless payment end-to-end (web relayer + anvil)
STATUS.md                    build log (RPC status, funds, milestones, blockers)
demo.md                      demo script for judges (steps + expected output)
```

Built on the [Aevum starter kit](https://github.com/qday-io/aevum-starter-kit) (MIT) — its
`Checkout`, relayer pattern, fork tooling and web shell are reused and credited; the allowance
contract, UI, relay route and agent script are new.

## Quickstart (5 minutes, no funds needed)

You need Node 22+, pnpm and Foundry (`foundryup`).

```bash
git clone <this repo>
cd agentpay
make install          # Solidity libs + JS packages
make check            # build, Shanghai opcode check, unit tests, fork tests
```

Run the whole flow against a local chain (MockUSD8, free balances):

```bash
# terminal 1: empty local chain with Aevum's EVM rules
make anvil
# terminal 2: deploy + run the full flow, then verify balances
./scripts/e2e-anvil.sh        # grant -> approve -> invoice -> agent pays
./scripts/e2e-agent.sh        # the agent loop pays an invoice by itself
./scripts/e2e-gasless.sh      # gasless: owner signs, relayer submits
```

Or run the web app against the local chain:

```bash
make anvil
make deploy-allowance-local   # prints the AgentAllowance address
cp web/.env.example web/.env.local
#   NEXT_PUBLIC_NETWORKS=local
#   NEXT_PUBLIC_ALLOWANCE_LOCAL=<address from deploy>
#   RELAYER_PRIVATE_KEY=<an anvil test key>  (optional: enables gasless mode)
make dev                      # http://localhost:3000/allowance
```

Against a local copy of the real testnet (real tUSD8, still no funds needed):

```bash
make fork                     # local copy of Aevum on 127.0.0.1:8555 (chain 440050)
make deploy-allowance-fork
make deal TO=<your wallet>    # 100 tUSD8 + 10 tQDAY, on the fork only
```

## Deploy to Aevum testnet

```bash
cast wallet import agentpay-deployer --interactive   # paste the key of a TEST wallet
# fund it: 5 tQDAY from https://faucet.qday.info (needs ~0.0001 ETH / 1 USDT / 1 USDC
# on Ethereum mainnet for the recipient), or 1 tQDAY + 5 tUSD8 from the QDay Discord
# faucet (/faucet <address> in #verify after reacting ✅). The web faucet gives tQDAY
# only — tUSD8 comes from the Discord faucet.
make deploy-allowance-aevum ACCOUNT=agentpay-deployer
```

Then set `NEXT_PUBLIC_ALLOWANCE_AEVUM` in `web/.env.local` and add `aevum` to
`NEXT_PUBLIC_NETWORKS`. The explorer's contract verifier isn't working yet, so record the
deployed address, the exact commit and a few transaction hashes here and in the submission
instead of a verification link.

## Deployments

| Network | AgentAllowance | Token | Status |
| --- | --- | --- | --- |
| Aevum testnet (44005) | `0x5e5ae880aa0ca6f25859322126d0fd1db327958d` | tUSD8 `0x456569838f1d43009A91ebA4263147Afd7233483` | **DEPLOYED 28 Nov 2026 ~14:57 WIB** — deploy tx `0x3ed4cc1dd5fa4b5ad805d8ec77d4d85b74039e9e6f833be5cdb905430e037b95` (block 4,328,108), verified on [explorer](https://explorer-test.qday.info/address/0x5e5ae880aa0ca6f25859322126d0fd1db327958d). E2E green on-chain (grant → agent pays 1 tUSD8; payee 1,000,000, spent 1,000,000, paid true). Agent-pay tx `0xa1412722601cd4e25a583b1709abafb7dcd0a2efab6dc55a9f566fa07bb098c8`; grant tx `0x32ead5e8693998d95282bb6cc3577ec09b661b849945fbd76ef7ec3c00886a21`; invoice tx `0x5e35dcc17c020778ef740bb6374eaead6c0710f4a87d2eba8a01ac7006519d11`. Gasless payment on testnet DONE 28 Nov ~15:19 WIB — EIP-3009 + relayer, tx `0x76c6df27de7ac9a26a7e00a0cc04957b773fe3f6b0b0933e91400591ade6bf9f` (invoice 2 paid, payee 2.0 tUSD8). No git repo yet — commit n/a. |
| Local anvil (31337, ephemeral) | `0x9fE46736679d2D9a65F0992F2272dE9f3c7fa6e0` | MockUSD8 `0x5FbDB2315678afecb367f032d93F642f64180aa3` | Verified by `scripts/e2e-anvil.sh` (fresh anvil each run; addresses are deterministic). |

**Web UI — LIVE 1 Dec 2026 ~03:36 WIB:** https://aevum-agentpay-sarjanacrypto10.vercel.app
(Vercel, production, public — no login wall). Verified live: `GET /api/relay-allowance` returns
`enabled: true` with relayer `0xd5eBe65AEA26cBb23905678919cA479E18A73Ce7` (funded 0.05 tQDAY);
`/allowance` loads grant 0 from the chain (spent 2.0 / 5.0 tUSD8, remaining 3.0).

## Roadmap

### Near-term (before Demo Day, 15 Dec)
- Security review of `AgentAllowance.sol` (internal + external review) and a public audit
  report before any mainnet use.
- Multi-payee batching: pay several invoices from one grant in a single transaction.
- ERC-8004 agent identity: register agents by verifiable on-chain identity instead of raw
  addresses.
- Shared rate-limit store (Redis/Upstash) for the relayer, so limits survive serverless
  cold starts (today they live in process memory).

### Mid-term (future — not built yet)
- Recurring subscriptions: allowances that auto-renew each billing period with monthly caps.
- Multi-chain: the same allowance primitive on other EVM networks.
- Merchant dashboard + invoicing API for teams running many agents.

> Mainnet items above are future work. Today AgentPay runs only on the Aevum testnet with
> test tokens (tUSD8 / tQDAY).

## Business model

- **Who pays:** merchants and agent operators who want agents to pay invoices without
  handing over wallet keys.
- **How:** a small service fee on gasless (relayed) payments — charged only when value moves,
  as a share of the settled invoice or a flat fee per payment. Creating grants and invoices
  stays free.
- **Team tier (optional SaaS):** multi-agent management, higher relayer limits, audit exports
  and priority support for teams.
- **Why it works:** the allowance primitive is the moat — scoped, capped, revocable
  enforcement happens on-chain, so the product is trust-minimized rather than a custodial
  promise. Fees scale with settled volume, not with seats.

## Demo

See [demo.md](demo.md) — a 10-minute script: grant, invoice, agent pays, gasless payment,
revocation, and what to check on the explorer. The three `scripts/e2e-*.sh` scripts are the
same flow automated, with expected outputs printed at each step.

## Things that differ from Ethereum (Aevum testnet)

- **Shanghai EVM**: no `MCOPY`, `TSTORE`/`TLOAD` or blob opcodes. Keep `evm_version = "shanghai"`;
  `make build` runs a Shanghai opcode check. Anvil hides this (it runs Cancun by default) — the
  Makefile passes `--hardfork shanghai`.
- **1,000-block log limit**: `eth_getLogs` over more than 1,000 blocks fails. Use `getLogsChunked`
  from `@aevum-kit/aevum`.
- **No WebSocket RPC**: poll over HTTPS.
- **Explorer verification** doesn't work yet: share addresses + the exact commit instead.
- **Legacy transactions**: the kit's scripts and relayer send legacy (type 0) transactions.

## Technologies

Solidity 0.8.24 (Shanghai EVM) · Foundry · OpenZeppelin (SafeERC20, ReentrancyGuard) ·
TypeScript · Next.js 16 · viem / wagmi / RainbowKit · EIP-3009 (USDC-style signed transfers) ·
Aevum testnet (chain 44005).

## Licenses and credit

- This project: MIT (see LICENSE).
- [Aevum starter kit](https://github.com/qday-io/aevum-starter-kit) (MIT): `Checkout.sol`,
  the relayer pattern and rails, the fork/anvil tooling, and the web shell are reused.
- [OpenZeppelin Contracts](https://github.com/OpenZeppelin/openzeppelin-contracts) (MIT).
- No private keys, `.env` files or API keys are in this repo or its history. Test wallets used
  for development live outside the repo with 0600 permissions.
