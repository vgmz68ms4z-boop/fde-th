#!/usr/bin/env bash
# status.sh — one-screen dashboard: L1 EVM, P-chain, and ValidatorManager state.
# usage: tools/status.sh
source "$(dirname "${BASH_SOURCE[0]}")/_common.sh"

echo "== L1 (subnet-evm) =="
echo "  rpc          : $(rpc)"
echo "  chainId      : $(cast chain-id --rpc-url "$(rpc)" 2>/dev/null || echo '?')"
echo "  height       : $(cast block-number --rpc-url "$(rpc)" 2>/dev/null || echo '?')"
echo "  baseFee(wei) : $(cast base-fee --rpc-url "$(rpc)" 2>/dev/null || echo '?')"
if [ -n "${NODE_URI:-}" ] && [ -n "${BLOCKCHAIN_ID:-}" ]; then
  bs=$(curl -s -X POST --data "{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"info.isBootstrapped\",\"params\":{\"chain\":\"$BLOCKCHAIN_ID\"}}" -H 'content-type:application/json' "$NODE_URI/ext/info" | jq -r '.result.isBootstrapped // "?"')
  echo "  blockchainID : $BLOCKCHAIN_ID"
  echo "  bootstrapped : $bs"
fi

if [ -n "${NODE_URI:-}" ]; then
  echo "== P-chain =="
  echo "  height       : $(pchain platform.getHeight | jq -r '.result.height // "?"')"
  if [ -n "${SUBNET_ID:-}" ]; then
    n=$(pchain platform.getCurrentValidators "{\"subnetID\":\"$SUBNET_ID\"}" | jq -r '.result.validators|length')
    echo "  subnet       : $SUBNET_ID"
    echo "  L1 validators: $n"
  fi
fi

if [ -n "${VM_ADDR:-}" ]; then
  echo "== ValidatorManager =="
  echo "  address      : $VM_ADDR"
  echo "  owner        : $(cast call "$VM_ADDR" 'owner()(address)' --rpc-url "$(rpc)" 2>/dev/null || echo '?')"
  echo "  l1TotalWeight: $(cast call "$VM_ADDR" 'l1TotalWeight()(uint64)' --rpc-url "$(rpc)" 2>/dev/null || echo '?')"
  [ -n "${POA_ADDR:-}" ] && echo "  PoAManager   : $POA_ADDR (owner $(cast call "$POA_ADDR" 'owner()(address)' --rpc-url "$(rpc)" 2>/dev/null || echo '?'))"
fi
