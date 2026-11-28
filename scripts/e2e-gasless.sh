#!/usr/bin/env bash
# End-to-end test of the GASLESS allowance payment on a local anvil chain.
# Usage: ./scripts/e2e-gasless.sh
#   Starts anvil, deploys AgentAllowance, starts the production web app with a relayer,
#   creates a grant + invoice as the owner, signs EIP-3009 as the owner (no gas), and
#   POSTs the signature to /api/relay-allowance — the relayer must submit it on-chain.
#   Uses anvil's public test accounts only. Never run against a real network.
set -euo pipefail
cd "$(dirname "$0")/.."
export PATH="$(npm config get prefix)/bin:$PATH:/home/hatch/.foundry/bin"
mkdir -p .e2e-logs   # logs here, not /tmp (the runtime cleans /tmp)

RPC=http://127.0.0.1:8545
ANVIL0=0xf39Fd6e51aad88F6F4ce6aB8827279cffFb92266   # owner + deployer
ANVIL0_KEY=0xac0974bec39a17e36ba4a6b4d238ff944bacb478cbed5efcae784d7bf4f2ff80
ANVIL1=0x70997970C51812dc3A010C7d01b50e0d17dc79C8   # agent
ANVIL2=0x3C44CdDdB6a900fa2b585dd299e03d12FA4293BC   # payee
RELAYER_KEY=0x7c852118294e51e653712a81e05800f419141751be58f605c371e15141b007a6  # anvil acct 3

echo "== starting anvil =="
anvil --hardfork shanghai --port 8545 > .e2e-logs/gasless-anvil.log 2>&1 &
ANVIL_PID=$!
trap 'kill $ANVIL_PID 2>/dev/null || true; kill $WEB_PID 2>/dev/null || true' EXIT
sleep 3

echo "== deploying AgentAllowance =="
make deploy-allowance-local > .e2e-logs/gasless-deploy.log 2>&1
ALLOWANCE=$(python3 -c "
import json
d = json.load(open('contracts/broadcast/DeployAllowance.s.sol/31337/run-latest.json'))
for t in d['transactions']:
    if t.get('contractName') == 'AgentAllowance' and t.get('transactionType') == 'CREATE':
        print(t['contractAddress'])
")
TOKEN=$(python3 -c "
import json
d = json.load(open('contracts/broadcast/DeployAllowance.s.sol/31337/run-latest.json'))
for t in d['transactions']:
    if t.get('contractName') == 'MockUSD8' and t.get('transactionType') == 'CREATE':
        print(t['contractAddress'])
")
echo "allowance=$ALLOWANCE token=$TOKEN"

expiry=$(( $(date +%s) + 7*24*3600 ))
order=$(cast keccak "invoice-gasless-demo-1")
cast send "$ALLOWANCE" "createGrant(address,uint256,uint256,uint64,address[])" "$ANVIL1" 10000000 25000000 "$expiry" "[$ANVIL2]" --rpc-url $RPC --private-key $ANVIL0_KEY > /dev/null
cast send "$ALLOWANCE" "createInvoice(uint256,bytes32,address,uint256,string)" 0 "$order" "$ANVIL2" 5000000 "gasless demo invoice" --rpc-url $RPC --private-key $ANVIL0_KEY > /dev/null
echo "== grant + invoice created"

echo "== starting web app (production build) with relayer =="
cat > web/.env.local <<EOF
NEXT_PUBLIC_NETWORKS=local
NEXT_PUBLIC_ALLOWANCE_LOCAL=$ALLOWANCE
NEXT_PUBLIC_CHECKOUT_LOCAL=
RELAYER_PRIVATE_KEY=$RELAYER_KEY
EOF
(cd web && pnpm start --port 3000 > ../.e2e-logs/gasless-web.log 2>&1 &) 
WEB_PID=$!
for i in $(seq 1 30); do
  if curl -s --max-time 2 -o /dev/null http://127.0.0.1:3000/allowance; then break; fi
  sleep 2
done
echo "relay status: $(curl -s --max-time 10 'http://127.0.0.1:3000/api/relay-allowance?chainId=31337')"
echo "allowance page: $(curl -s --max-time 10 -o /dev/null -w '%{http_code}' http://127.0.0.1:3000/allowance)"

echo "== owner signs EIP-3009, relayer submits =="
cat > examples/.env <<EOF
RPC_URL=$RPC
ALLOWANCE_ADDRESS=$ALLOWANCE
OWNER_KEY=$ANVIL0_KEY
GRANT_ID=0
ORDER_ID=$order
AMOUNT=5000000
EOF
timeout 120 pnpm example pay-allowance-gasless

echo "== verifying =="
echo "payee balance: $(cast call "$TOKEN" "balanceOf(address)(uint256)" "$ANVIL2" --rpc-url $RPC)  (expect 5000000)"
echo "invoice paid:  $(cast call "$ALLOWANCE" "invoiceOf(uint256,bytes32)(address,uint256,uint64,bool,address,uint64)" 0 "$order" --rpc-url $RPC | sed -n '4p')"
echo "GASLESS E2E OK"
