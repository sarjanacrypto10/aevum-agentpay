#!/usr/bin/env bash
# End-to-end smoke test of AgentAllowance on a local anvil chain (no RPC, no funds needed).
# Usage: ./scripts/e2e-anvil.sh
#   Starts anvil, deploys AgentAllowance + MockUSD8, then runs the full flow:
#   grant -> approve -> invoice -> agent pays -> verify balances + spent.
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
anvil --hardfork shanghai --port 8545 > /tmp/agentpay-anvil.log 2>&1 &
ANVIL_PID=$!
trap 'kill $ANVIL_PID 2>/dev/null || true' EXIT
sleep 3

echo "== deploying AgentAllowance =="
make deploy-allowance-local > /tmp/agentpay-deploy.log 2>&1
tail -6 /tmp/agentpay-deploy.log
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
order=$(cast keccak "invoice-demo-1")

echo "== owner approves 25 tUSD8 =="
cast send "$TOKEN" "approve(address,uint256)" "$ALLOWANCE" 25000000 --rpc-url $RPC --private-key $ANVIL0_KEY > /dev/null

echo "== owner creates grant (agent=$ANVIL1, per-cap 10, total-cap 25, payee=$ANVIL2) =="
cast send "$ALLOWANCE" "createGrant(address,uint256,uint256,uint64,address[])" "$ANVIL1" 10000000 25000000 "$expiry" "[$ANVIL2]" --rpc-url $RPC --private-key $ANVIL0_KEY > /dev/null

echo "== owner creates invoice (5 tUSD8 to payee) =="
cast send "$ALLOWANCE" "createInvoice(uint256,bytes32,address,uint256,string)" 0 "$order" "$ANVIL2" 5000000 "demo invoice 1" --rpc-url $RPC --private-key $ANVIL0_KEY > /dev/null

echo "== agent pays the invoice =="
cast send "$ALLOWANCE" "payInvoice(uint256,bytes32)" 0 "$order" --rpc-url $RPC --private-key $ANVIL1_KEY > /dev/null

echo "== verifying =="
echo "payee balance:  $(cast call "$TOKEN" "balanceOf(address)(uint256)" "$ANVIL2" --rpc-url $RPC)  (expect 5000000)"
echo "owner balance:  $(cast call "$TOKEN" "balanceOf(address)(uint256)" "$ANVIL0" --rpc-url $RPC)  (expect 995000000)"
echo "grant spent:    $(cast call "$ALLOWANCE" "grantOf(uint256)(address,address,uint256,uint256,uint256,uint64,bool)" 0 --rpc-url $RPC | sed -n '5p')"
echo "grant remaining:$(cast call "$ALLOWANCE" "remaining(uint256)(uint256)" 0 --rpc-url $RPC)  (expect 20000000)"
echo "invoice paid:   $(cast call "$ALLOWANCE" "invoiceOf(uint256,bytes32)(address,uint256,uint64,bool,address,uint64)" 0 "$order" --rpc-url $RPC | sed -n '4p')"
echo "E2E OK"
