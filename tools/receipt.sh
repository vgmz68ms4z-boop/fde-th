#!/usr/bin/env bash
# receipt.sh — transaction receipt + execution result (success/revert, gas, logs, deployment).
# usage: tools/receipt.sh <txhash> [field]
source "$(dirname "${BASH_SOURCE[0]}")/_common.sh"
H="${1:?usage: receipt.sh <txhash> [field]}"; FIELD="${2:-}"
if [ -n "$FIELD" ]; then cast receipt --rpc-url "$(rpc)" "$H" "$FIELD"; exit 0; fi
j=$(cast receipt "$H" --rpc-url "$(rpc)" --json)
st=$(echo "$j" | jq -r '.status')
echo "status         : $st  ($([ "$st" = "0x1" ] && echo SUCCESS || echo REVERTED))"
echo "block          : $(( $(echo "$j" | jq -r '.blockNumber') ))"
echo "from           : $(echo "$j" | jq -r '.from')"
echo "to             : $(echo "$j" | jq -r '.to // "(contract creation)"')"
echo "contractCreated: $(echo "$j" | jq -r '.contractAddress // "-"')"
echo "gasUsed        : $(( $(echo "$j" | jq -r '.gasUsed') ))"
echo "logs           : $(echo "$j" | jq -r '.logs | length')  (use tools/logs.sh tx $H to read them)"
