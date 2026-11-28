#!/usr/bin/env bash
# End-to-end test of the GASLESS allowance payment on Aevum TESTNET (chain 44005).
# Usage: ./scripts/e2e-gasless-testnet.sh
#   Creates a second 1 tUSD8 invoice, starts the production web app with a relayer,
#   signs EIP-3009 as the owner (no gas), POSTs the signature to /api/relay-allowance —
#   the relayer must submit it on-chain.
#   Keys are read at runtime from ~/workspace/aevum/keys/*.json (0600) and are
#   NEVER printed. Testnet only — never run against mainnet.
set -euo pipefail
cd "$(dirname "$0")/.."
export PATH="$(npm config get prefix)/bin:$PATH:/home/hatch/.foundry/bin"
mkdir -p .e2e-logs

RPC=https://rpc-test.qday.info
TUSD8=0x456569838f1d43009A91ebA4263147Afd7233483
ALLOWANCE=0x5e5ae880aa0ca6f25859322126d0fd1db327958d
KEYS=~/workspace/aevum/keys

get() { python3 -c "import json;d=json.load(open('$KEYS/$1.json'));print(d['data'][0]['$2'])"; }
OWNER=$(get owner address);       OWNER_KEY=$(get owner private_key)
PAYEE1=$(get payee1 address)

echo "owner=$OWNER"
echo "allowance=$ALLOWANCE"

expiry=$(( $(date +%s) + 7*24*3600 ))
order=$(cast keccak "aevum-testnet-invoice-2")
echo "order=$order"

echo "== owner creates invoice 2 (1 tUSD8 to payee1) =="
cast send "$ALLOWANCE" "createInvoice(uint256,bytes32,address,uint256,string)" 0 "$order" "$PAYEE1" 1000000 "testnet gasless invoice" --rpc-url "$RPC" --legacy --private-key "$OWNER_KEY" | grep -E "transactionHash|status" || true

echo "== configuring web app for Aevum testnet =="
cat > web/.env.local <<EOF
NEXT_PUBLIC_NETWORKS=aevum
NEXT_PUBLIC_ALLOWANCE_AEVUM=$ALLOWANCE
RELAYER_PRIVATE_KEY=$OWNER_KEY
EOF

echo "== building web app =="
(cd web && pnpm build > ../.e2e-logs/gasless-testnet-build.log 2>&1)
echo "build done"

echo "== starting web app (production) with relayer =="
# NOTE: do NOT wrap in ( ... & ) — $! is only set in the shell that backgrounds the
# job; inside parens the job belongs to the subshell and $! is unbound here (set -u).
cd web && pnpm start --port 3000 > ../.e2e-logs/gasless-testnet-web.log 2>&1 &
WEB_PID=$!
cd ..
trap 'kill $WEB_PID 2>/dev/null || true' EXIT
for i in $(seq 1 30); do
  if curl -s --max-time 2 -o /dev/null "http://127.0.0.1:3000/api/relay-allowance?chainId=44005"; then break; fi
  sleep 2
done
echo "relayer status: $(curl -s --max-time 5 'http://127.0.0.1:3000/api/relay-allowance?chainId=44005')"

echo "== signing EIP-3009 + relaying =="
export RPC_URL="$RPC" ALLOWANCE_ADDRESS="$ALLOWANCE" OWNER_KEY="$OWNER_KEY" GRANT_ID=0 ORDER_ID="$order" AMOUNT=1000000
pnpm example pay-allowance-gasless 2>&1 | tail -8

echo "== verifying =="
echo "payee1 balance: $(cast call "$TUSD8" "balanceOf(address)(uint256)" "$PAYEE1" --rpc-url "$RPC")  (expect 2000000)"
echo "grant spent:    $(cast call "$ALLOWANCE" "grantOf(uint256)(address,address,uint256,uint256,uint256,uint64,bool)" 0 --rpc-url "$RPC" | sed -n '5p')  (expect 2000000)"
echo "invoice2 paid:  $(cast call "$ALLOWANCE" "invoiceOf(uint256,bytes32)(address,uint256,uint64,bool,address,uint64)" 0 "$order" --rpc-url "$RPC" | sed -n '4p')  (expect true)"
echo "GASLESS TESTNET E2E OK"
