#!/usr/bin/env bash
# validators.sh — validator-set observability, cross-checking P-chain vs the on-chain manager.
# usage: tools/validators.sh
source "$(dirname "${BASH_SOURCE[0]}")/_common.sh"
need NODE_URI SUBNET_ID

echo "== P-chain validators (subnet $SUBNET_ID) =="
vs=$(pchain platform.getCurrentValidators "{\"subnetID\":\"$SUBNET_ID\"}")
echo "$vs" | jq -r '.result.validators[] | "  nodeID=\(.nodeID) weight=\(.weight) validationID=\(.validationID)"'
echo "  count: $(echo "$vs" | jq -r '.result.validators|length')"

if [ -n "${VM_ADDR:-}" ]; then
  echo "== ValidatorManager ($VM_ADDR) =="
  echo "  owner        : $(cast call "$VM_ADDR" 'owner()(address)' --rpc-url "$(rpc)")"
  echo "  l1TotalWeight: $(cast call "$VM_ADDR" 'l1TotalWeight()(uint64)' --rpc-url "$(rpc)")"
  echo "$vs" | jq -r '.result.validators[].validationID' | while read -r vid; do
    [ -n "$vid" ] || continue
    h=$(cb58_to_hex "$vid")
    v=$(cast call "$VM_ADDR" 'getValidator(bytes32)((uint8,bytes,uint64,uint64,uint64,uint64,uint64,uint64))' "$h" --rpc-url "$(rpc)" 2>/dev/null || echo "n/a")
    echo "  $vid -> getValidator=$v"
    echo "     (status: 0 Unknown 1 PendingAdded 2 Active 3 PendingRemoved 4 Completed 5 Invalidated)"
  done
fi
