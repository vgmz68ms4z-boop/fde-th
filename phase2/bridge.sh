#!/usr/bin/env bash
# Phase 2 — reusable bridge: cash (C-Chain ERC-20) -> native (L1) to <recipient>.
# usage: bridge.sh <recipientL1> <amountWei>
# ewoq holds the cash; approves + ERC20TokenHome.send; waits for the relayer to mint on L1.
source "$(dirname "$0")/_common.sh"
need ERC20_HOME NATIVE_REMOTE CASH_TOKEN BLOCKCHAIN_ID L1_RPC
TO=${1:?usage: bridge.sh <recipient> <amountWei>}
AMT=${2:?usage: bridge.sh <recipient> <amountWei>}

L1_BID_HEX=$(cb58_to_hex "$BLOCKCHAIN_ID")
ZERO=0x0000000000000000000000000000000000000000

before=$(cast balance "$TO" --rpc-url "$L1_RPC")
say "bridge $AMT cash -> native to $TO (L1 balance before: $before)"
cast send "$CASH_TOKEN" 'approve(address,uint256)' "$ERC20_HOME" "$AMT" \
  --private-key "$EWOQ_PK" --rpc-url "$C_RPC" >/dev/null
cast send "$ERC20_HOME" \
  'send((bytes32,address,address,address,uint256,uint256,uint256,address),uint256)' \
  "($L1_BID_HEX,$NATIVE_REMOTE,$TO,$ZERO,0,0,200000,$ZERO)" "$AMT" \
  --private-key "$EWOQ_PK" --rpc-url "$C_RPC" >/dev/null

want=$(echo "$before + $AMT" | bc)
for i in $(seq 1 60); do
  [ "$(cast balance "$TO" --rpc-url "$L1_RPC")" = "$want" ] && { say "delivered ✓ (L1 balance: $want)"; exit 0; }
  sleep 2
done
die "bridge not delivered (L1 balance $(cast balance "$TO" --rpc-url "$L1_RPC"), wanted $want)"
