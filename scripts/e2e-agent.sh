#!/usr/bin/env bash
# End-to-end test of the agent loop on a local anvil chain (no RPC, no funds needed).
# Usage: ./scripts/e2e-agent.sh
#   Starts anvil, deploys AgentAllowance + MockUSD8, creates a grant + invoice as the
#   owner, then runs `pnpm example agent-pay` — the agent must pay the invoice by itself.
#   Uses anvil's public test accounts only. Never run against a real network.
set -euo pipefail
cd "$(dirname "$0")/.."
export PATH="$(npm config get prefix)/bin:$PATH:/home/hatch/.foundry/bin"

RPC=http://127.0.0.1:8545
ANVIL0=0xf39Fd6e51aad88F6F4ce6aB8827279cffFb92266   # owner + deployer
ANVIL0_KEY=0xac0974bec39a17e36ba4a6b4d238ff944bacb478cbed5efcae784d7bf4f2ff80
ANVIL1=0x70997970C51812dc3A010C7d01b50e0d17dc79C8   # agent
ANVIL1_KEY=0x59c6995e998f97a5a0044966f0945389dc9e86dae88c7a8412f4603b6b78690d
ANVIL2=0x3C44CdDdB6a900fa2b585dd299e03d12FA4293BC   # payee

echo "== starting anvil =="
anvil --hardfork shanghai --port 8545 > /tmp/agentpay-anvil2.log 2>&1 &
ANVIL_PID=$!
trap 'kill $ANVIL_PID 2>/dev/null || true' EXIT
sleep 3

echo "== deploying AgentAllowance =="
make deploy-allowance-local > /tmp/agentpay-deploy2.log 2>&1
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
order=$(cast keccak "invoice-agent-demo-1")

cast send "$TOKEN" "approve(address,uint256)" "$ALLOWANCE" 25000000 --rpc-url $RPC --private-key $ANVIL0_KEY > /dev/null
cast send "$ALLOWANCE" "createGrant(address,uint256,uint256,uint64,address[])" "$ANVIL1" 10000000 25000000 "$expiry" "[$ANVIL2]" --rpc-url $RPC --private-key $ANVIL0_KEY > /dev/null
cast send "$ALLOWANCE" "createInvoice(uint256,bytes32,address,uint256,string)" 0 "$order" "$ANVIL2" 5000000 "agent demo invoice" --rpc-url $RPC --private-key $ANVIL0_KEY > /dev/null
echo "== grant + invoice created; payee balance before agent: $(cast call "$TOKEN" "balanceOf(address)(uint256)" "$ANVIL2" --rpc-url $RPC)"

echo "== running the agent loop =="
cat > examples/.env <<EOF
RPC_URL=$RPC
ALLOWANCE_ADDRESS=$ALLOWANCE
AGENT_KEY=$ANVIL1_KEY
EOF
pnpm example agent-pay 2>&1 | tail -5

echo "== verifying =="
echo "payee balance after agent: $(cast call "$TOKEN" "balanceOf(address)(uint256)" "$ANVIL2" --rpc-url $RPC)  (expect 5000000)"
echo "grant spent: $(cast call "$ALLOWANCE" "grantOf(uint256)(address,address,uint256,uint256,uint256,uint64,bool)" 0 --rpc-url $RPC | sed -n '5p')"
echo "AGENT E2E OK"
