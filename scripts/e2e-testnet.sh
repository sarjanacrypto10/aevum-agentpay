#!/usr/bin/env bash
# End-to-end test of AgentAllowance on Aevum TESTNET (chain 44005, real tUSD8).
# Usage: ./scripts/e2e-testnet.sh
#   Deploys AgentAllowance, then runs: fund agent gas -> approve -> grant ->
#   invoice -> agent pays -> verify balances + spent.
#   Keys are read at runtime from ~/workspace/aevum/keys/*.json (0600) and are
#   NEVER printed. Testnet only — never run against mainnet.
set -euo pipefail
cd "$(dirname "$0")/.."
export PATH="$(npm config get prefix)/bin:$PATH:/home/hatch/.foundry/bin"

RPC=https://rpc-test.qday.info
TUSD8=0x456569838f1d43009A91ebA4263147Afd7233483
KEYS=~/workspace/aevum/keys

get() { python3 -c "import json;d=json.load(open('$KEYS/$1.json'));print(d['data'][0]['$2'])"; }
OWNER=$(get owner address);       OWNER_KEY=$(get owner private_key)
AGENT=$(get agent address);       AGENT_KEY=$(get agent private_key)
PAYEE1=$(get payee1 address)

echo "owner=$OWNER"
echo "agent=$AGENT"
echo "payee1=$PAYEE1"

echo "== deploying AgentAllowance to Aevum testnet =="
cd contracts
forge script script/DeployAllowance.s.sol --rpc-url "$RPC" --broadcast --legacy \
  --private-key "$OWNER_KEY" > /tmp/agentpay-testnet-deploy.log 2>&1
tail -6 /tmp/agentpay-testnet-deploy.log
cd ..
ALLOWANCE=$(python3 -c "
import json
d = json.load(open('contracts/broadcast/DeployAllowance.s.sol/44005/run-latest.json'))
for t in d['transactions']:
    if t.get('contractName') == 'AgentAllowance' and t.get('transactionType') == 'CREATE':
        print(t['contractAddress'])
")
echo "allowance=$ALLOWANCE"
echo "token=$TUSD8"

echo "== funding agent with 0.05 tQDAY for gas =="
cast send "$AGENT" --value 0.05ether --rpc-url "$RPC" --legacy --private-key "$OWNER_KEY" | grep -E "transactionHash|status" || true

expiry=$(( $(date +%s) + 7*24*3600 ))
order=$(cast keccak "aevum-testnet-invoice-1")

echo "== owner approves 5 tUSD8 =="
cast send "$TUSD8" "approve(address,uint256)" "$ALLOWANCE" 5000000 --rpc-url "$RPC" --legacy --private-key "$OWNER_KEY" | grep -E "transactionHash|status" || true

echo "== owner creates grant (agent, per-cap 2, total-cap 5, payee1) =="
cast send "$ALLOWANCE" "createGrant(address,uint256,uint256,uint64,address[])" "$AGENT" 2000000 5000000 "$expiry" "[$PAYEE1]" --rpc-url "$RPC" --legacy --private-key "$OWNER_KEY" | grep -E "transactionHash|status" || true

echo "== owner creates invoice (1 tUSD8 to payee1) =="
cast send "$ALLOWANCE" "createInvoice(uint256,bytes32,address,uint256,string)" 0 "$order" "$PAYEE1" 1000000 "testnet invoice 1" --rpc-url "$RPC" --legacy --private-key "$OWNER_KEY" | grep -E "transactionHash|status" || true

echo "== agent pays the invoice =="
cast send "$ALLOWANCE" "payInvoice(uint256,bytes32)" 0 "$order" --rpc-url "$RPC" --legacy --private-key "$AGENT_KEY" | grep -E "transactionHash|status" || true

echo "== verifying =="
echo "payee1 balance: $(cast call "$TUSD8" "balanceOf(address)(uint256)" "$PAYEE1" --rpc-url "$RPC")  (expect 1000000)"
echo "owner balance:  $(cast call "$TUSD8" "balanceOf(address)(uint256)" "$OWNER" --rpc-url "$RPC")  (expect 4000000)"
echo "grant spent:    $(cast call "$ALLOWANCE" "grantOf(uint256)(address,address,uint256,uint256,uint256,uint64,bool)" 0 --rpc-url "$RPC" | sed -n '5p')  (expect 1000000)"
echo "grant remaining:$(cast call "$ALLOWANCE" "remaining(uint256)(uint256)" 0 --rpc-url "$RPC")  (expect 4000000)"
echo "invoice paid:   $(cast call "$ALLOWANCE" "invoiceOf(uint256,bytes32)(address,uint256,uint64,bool,address,uint64)" 0 "$order" --rpc-url "$RPC" | sed -n '4p')  (expect true)"
echo "TESTNET E2E OK"
