# AgentPay — "Agent Allowance" for Aevum Builder Challenge #1 — STATUS

Last updated: 2026-11-28 ~04:20 WIB (builder subagent)
Work dir: `~/workspace/aevum/agentpay/` (copy of qday-io/aevum-starter-kit, NOT the pristine kit at `~/workspace/aevum/kit/`)

## Concept (fixed)
**Agent Allowance**: an owner grants an AI agent a scoped, capped, expiring allowance to pay
tUSD8 invoices on Aevum testnet on their behalf. Grant = agent address + per-payment cap +
total cap + expiry + payee whitelist. Owner can revoke anytime. Every grant/payment/revoke
emits an auditable event. Gasless payment via EIP-3009 + relayer (kit pattern) so the payer
needs no gas. NOT an escrow (a "Lamplight Escrow" entry already exists).

Targets the published judging criteria: agentic mechanics, safety (least-privilege, expiry,
spend caps, revocation, audit trail), platform integration (sponsored tx, scoped keys).

## Milestones
- [x] Setup: kit copied to `agentpay/`; toolchain node 24 / pnpm 12.23 / forge+cast 1.10.1; kit unit tests 11/11 pass (parent-verified)
- [x] Kit read: Checkout.sol, Checkout.t.sol, Deploy.s.sol, Makefile, README (docs fetched by parent)
- [x] RPC status: **ALIVE** (corrected 28 Nov ~12:00 WIB) — `eth_chainId` returns `0xabe5`; the earlier "outage" was the VM's egress sentinel blocking POSTs (HTTP 403), not the RPC. Re-verified 28 Nov ~15:00 WIB.
- [x] Faucet claim LANDED 28 Nov ~14:54 WIB (user claimed manually from their phone): deployer 1 tQDAY + 5 tUSD8 on-chain.
- [x] Contracts: `contracts/src/AgentAllowance.sol` written (grant + whitelist + invoice + pay + gasless payWithAuthorization + revoke + audit events). Build passes, **Shanghai-safe** (6 blobs checked).
- [x] Tests: `contracts/test/AgentAllowance.t.sol` — **26/26 pass** (incl. fuzz); kit Checkout 11/11 still pass; **37/37 total**. Fork tests written (`test/fork/AgentAllowanceFork.t.sol`, real tUSD8 via `deal`) — unrunnable until RPC is back.
- [x] Deploy script: `contracts/script/DeployAllowance.s.sol` + Makefile targets `deploy-allowance-local/fork/aevum`.
- [x] Test wallets generated (fresh, test-only, 0600 JSON in `~/workspace/aevum/keys/`, OUTSIDE the repo): owner 0x2e3c170581447Ba90AB5dbe32962D0919a4446Fd, agent 0x209A76992142BD3f495De835D2cC2f90F6461e6B, payee1 0xeA126D5e19CE2d573e7b004E43885d9B4A41dd72, payee2 0x588B978334096C848bCDc1F7b38189ad809EB145. Private keys NEVER in the repo, never in chat.
- [x] Local E2E on anvil (grant → approve → invoice → agent pays) — **PASSED 28 Nov ~03:55 WIB** via `scripts/e2e-anvil.sh`: payee +5.000000 tUSD8, owner 995.000000, spent 5.000000, remaining 20.000000, invoice paid=true. (Two script bugs fixed en route: broadcast-JSON parsing + wrong anvil keys from memory — keys now taken from anvil's own log.)
- [x] Web UI — **DONE 28 Nov ~04:10 WIB**: `web/src/app/allowance/page.tsx` (create grant with approve-exact-total-cap, grants list, register invoice, pay as agent, sign & pay gasless, revoke; activity feed with explorer links), `web/src/app/api/relay-allowance/route.ts` (gasless relay mirroring Checkout relay rails: own-allowance check, signer-must-be-owner, active-grant check, simulate-first, rate limits + daily cap), `allowanceAbi` in `packages/aevum/src/contracts.ts`, `AllowanceAuthorization` + `allowanceTypedData` in `packages/aevum/src/eip3009.ts`, `allowance` network + env vars in `web/src/lib/env.ts` + `web/.env.example`, Allowance nav link + "AgentPay · Aevum" brand in Header. Relay availability queried live (`GET /api/relay-allowance`) and the gasless button is disabled with a tooltip when the relayer is off. `pnpm -r typecheck` clean; `pnpm build` succeeds (9 routes, `/allowance` + `/api/relay-allowance` present).
- [x] Agent script — **DONE 28 Nov ~04:15 WIB**: `examples/src/agent-pay.ts` (`pnpm example agent-pay`, optional `POLL_SECONDS=60` watch mode). Watches `InvoiceCreated` events under grants it serves, skips revoked/expired/over-cap invoices, simulates then pays. **E2E PASSED on anvil** via `scripts/e2e-agent.sh`: agent paid 5 tUSD8 by itself, payee 0 → 5,000,000, grant spent 5,000,000.
- [x] Gasless E2E — **PASSED 28 Nov ~04:30 WIB** via `scripts/e2e-gasless.sh` (production web app + anvil relayer): relay status `{"enabled":true,"relayer":"0x90F79bf6EB2c4f870365E785982E1f101E93b906"}`, allowance page 200, owner signed EIP-3009 for grant 0, relay responded 200 with tx `0xe24ad1bca108991176413fc3ed2a74d87a5610aecbd7434518b6ca6adae019b7`, invoice paid on-chain, payee 5,000,000. Two fixes en route: (1) a one-off tsx sign script placed outside any package resolved the WRONG `@aevum-kit/aevum` (the kit's, which has no `allowanceAbi`) — replaced with a proper example `examples/src/pay-allowance-gasless.ts` (`pnpm example pay-allowance-gasless`, env-driven, verifies payment on-chain after relaying); (2) fork-test import path was wrong (`../src/` from `test/fork/` → `test/src/`, never compiled) — fixed to `../../src/AgentAllowance.sol`; `make build` + `make test` now green (37/37). Note: the first gasless run was killed by a session cleanup with no output (its `| tail` pipe swallowed the stream) — logs now go to `.e2e-logs/` (gitignored), not /tmp, and curls have `--max-time`.
- [x] README — **DONE 28 Nov ~04:20 WIB**: problem, architecture diagram, safety table, quickstart, local/fork/testnet deploy, deployments table (testnet TBD), tech, licenses/credits.
- [x] Demo script — **DONE 28 Nov ~04:20 WIB**: `demo.md` (10-min judge walkthrough: automated flows + UI steps + break-it tests + testnet steps).
- [x] Testnet deploy + end-to-end on-chain flow — **DEPLOYED 28 Nov ~14:57 WIB**: AgentAllowance `0x5e5ae880aa0ca6f25859322126d0fd1db327958d` (deploy tx `0x3ed4cc1dd5fa4b5ad805d8ec77d4d85b74039e9e6f833be5cdb905430e037b95`, block 4,328,108). Full E2E green via `scripts/e2e-testnet.sh` (grant → agent pays 1 tUSD8; agent-pay tx `0xa1412722601cd4e25a583b1709abafb7dcd0a2efab6dc55a9f566fa07bb098c8`). Re-verified on-chain by the 15:00 WIB watch run (contract code present, both receipts status 0x1). Watch job removed. Remaining: gasless on testnet (anvil only), public GitHub repo, demo video, DoraHacks submit before 11 Dec 15:00 WIB.

## Blockers
1. ~~Aevum testnet RPC unreachable from this VM~~ — resolved: RPC alive, egress approvals cleared.
2. ~~Testnet funds~~ — resolved: Discord faucet claim landed 28 Nov ~14:54 WIB (deployer 1 tQDAY + 5 tUSD8; after deploy+E2E: ~0.948 tQDAY, 4 tUSD8).

## Key facts
- Deadline: submissions close 11 Dec 2026 08:00 UTC (15:00 WIB). Judging 12–14 Dec, Demo Day 15 Dec.
- Registration: DONE (solo, airdroofito). 572 hackers listed; Builds tab shows no public builds.
- Judging: 7 criteria, NO weights published (UX, demo clarity, docs, innovation, technical
  quality/platform integration incl. smart accounts/scoped session keys/sponsored tx/ERC-8004,
  real-world utility, safety/trust incl. least-privilege/expiry/spend caps/revocation).
- Submission needs: public GitHub repo + demo video + live deployment + docs.
- Network: chain 44005, RPC https://rpc-test.qday.info, explorer https://explorer-test.qday.info,
  tUSD8 0x456569838f1d43009A91ebA4263147Afd7233483 (6 decimals, EIP-2612 + EIP-3009, domain name "tUSD8" v2).
- EVM Shanghai only. Explorer contract verification does NOT work yet — record addresses + exact commit + tx hashes in README.

## Testnet deploy — DONE 28 Nov 2026 ~14:57 WIB
- Faucet claim landed via the user's manual Discord join: deployer 0x2e3c170581447Ba90AB5dbe32962D0919a4446Fd
  now holds 1 tQDAY + 5 tUSD8 (verified on-chain 14:54 WIB).
- AgentAllowance deployed to Aevum testnet (chain 44005):
  contract 0x5e5ae880aa0ca6f25859322126d0fd1db327958d,
  deploy tx 0x3ed4cc1dd5fa4b5ad805d8ec77d4d85b74039e9e6f833be5cdb905430e037b95 (block 4,328,108),
  verified on explorer (creator = deployer). Deploy cmd: scripts/e2e-testnet.sh (forge script, --legacy).
- Full on-chain E2E green (scripts/e2e-testnet.sh): fund agent 0.05 tQDAY
  (0x8682d8c097576996fd30d2c80eb4877ac1906aab92b4a523f03e702767faae40) → approve 5 tUSD8
  (0xf43a6e61870e1832f24989e65455f8f2122c9d8b2b1a8c298956a4fec3b2f76c) → grant 0
  (agent 0x209A76992142BD3f495De835D2cC2f90F6461e6B, per-cap 2, total-cap 5, payee1, 7-day expiry)
  (0x32ead5e8693998d95282bb6cc3577ec09b661b849945fbd76ef7ec3c00886a21) → invoice 1 tUSD8
  (0x5e35dcc17c020778ef740bb6374eaead6c0710f4a87d2eba8a01ac7006519d11) → agent pays
  (0xa1412722601cd4e25a583b1709abafb7dcd0a2efab6dc55a9f566fa07bb098c8).
  Verified: payee1 1,000,000 (1 tUSD8), owner 4,000,000, grant spent 1,000,000,
  grant remaining 4,000,000, invoice paid true.
- Remaining: gasless payment on testnet (anvil only so far); public GitHub repo;
  demo video; live deployment hosting; DoraHacks submit before 11 Dec 15:00 WIB.
- aevum-deploy-watch cron removed (deploy done).

## Live deployment (Vercel) — 1 Dec 2026 ~03:00 WIB — BLOCKED on Vercel auth
- Production build VERIFIED locally: `pnpm --filter web build` passes (Next.js 16.4.3, 9 routes incl. `/allowance` + `/api/relay-allowance`).
- `web/vercel.json` added (Root Directory = `web`; install/build run from the pnpm workspace root).
- Fresh relayer wallet generated (test-only, 0600 `~/workspace/aevum/keys/relayer.json`): 0xd5eBe65AEA26cBb23905678919cA479E18A73Ce7 — funded with 0.05 tQDAY from the deployer (tx 0x6800fd5f306ef97cb91f31fa36f832dad6cd94c64aea3e62454ea6746dca9b62, block 4,541,640, success). Set as server-only `RELAYER_PRIVATE_KEY` in Vercel (never in the repo).
- Vercel env vars needed (Production): NEXT_PUBLIC_NETWORKS=aevum; NEXT_PUBLIC_ALLOWANCE_AEVUM=0x5e5ae880aa0ca6f25859322126d0fd1db327958d; NEXT_PUBLIC_DEPLOY_BLOCK_AEVUM=4328108; NEXT_PUBLIC_REPO_URL=https://github.com/sarjanacrypto10/aevum-agentpay; TRUSTED_IP_HEADER=x-vercel-forwarded-for; RELAYER_PRIVATE_KEY (server-only). No NEXT_PUBLIC_WC_PROJECT_ID (extension wallets work without it).
- **LIVE 1 Dec 2026 ~03:36 WIB:** user switched the Vercel connection to sarjanacrypto10 (~03:23 WIB) — team scope works there (the forfito10 connection never got the team grant despite Authorized Applications allow-all; `authorize_team_access` is not in this MCP wrapper). Project `aevum-agentpay` (prj_BTkSL1T3WGq1cQUNu7sLzUPZGqOR, Root Directory `web`) created from GitHub sarjanacrypto10/aevum-agentpay; all 6 Production env vars set (RELAYER_PRIVATE_KEY was initially the wrong key — the live endpoint returned the deployer address — fixed to the fresh relayer key and redeployed). SSO/deployment protection disabled so the site is public. Production deployment READY (dpl_BtfPaBRSvUpXtgcvQhjbobWqb9RE, commit 07f7d15): https://aevum-agentpay-sarjanacrypto10.vercel.app. Verified live with plain curl: `GET /api/relay-allowance` → `{"enabled":true,"relayer":"0xd5eBe65AEA26cBb23905678919cA479E18A73Ce7"}`; `/allowance` and `/` return 200; grant 0 reads spent 2.0 / 5.0 tUSD8 on-chain. Live URL added to README (commit d5ab9a0) — DoraHacks Build 52269 update still pending.
- README: Roadmap + Business model sections added 1 Dec (commit 07f7d15); live URL added 1 Dec ~03:36 WIB (commit d5ab9a0).

## Gasless payment on testnet — DONE 28 Nov 2026 ~15:19 WIB
- Invoice 2 (1 tUSD8 to payee1, grant 0) created on-chain
  (tx 0x729c93236b24efa4c6b5714939d2bb80e2d9dc431866419b6edafa5930e9f1ce, block 0x420bd1).
- Owner signed EIP-3009 off-chain (no gas; nonce 0x02b25315a17f44148d5b82303ad25938069306df061ab588b2ec34309b055d42,
  bound to grant 0 + invoice 2); production web relayer submitted
  payInvoiceWithAuthorization → relay 200,
  tx 0x76c6df27de7ac9a26a7e00a0cc04957b773fe3f6b0b0933e91400591ade6bf9f.
- Verified on-chain: invoice 2 paid true, payee1 2,000,000 (2 tUSD8),
  grant spent 2,000,000, remaining 3,000,000.
- Full flow (grant → agent pays → gasless pays) now green on Aevum testnet.
  Script: scripts/e2e-gasless-testnet.sh (fixed $! bug 15:16 WIB — see below).
- Lesson: `( ... & )` backgrounds the job INSIDE the subshell, so $! is unbound
  in the outer shell under `set -u` and the script dies before the CLI runs.
  Background the server directly (no parens) so $! is set in this shell.
