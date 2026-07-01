#!/usr/bin/env bash
# Phase 3 — Step E. Prove the done-when: node1 Active in BOTH P-Chain state and the L1
# ValidatorManager, reached via the staking flow (not the conversion tx), with the handoff proven
# and the L1 still producing. Read-only.
source "$(dirname "$0")/_common.sh"
need NODE_URI SUBNET_ID VM_ADDR STAKING_MANAGER NODE_ID NODE1_ID L1_RPC
STATE="$WORK/run/phase3-state.json"
VID_NODE1="${VALIDATION_ID_NODE1:-$( [ -f "$STATE" ] && jq -r '.validationID // ""' "$STATE" || echo "" )}"
[ -n "$VID_NODE1" ] || die "no node1 validationID (run register-validator.sh; or set VALIDATION_ID_NODE1)"
fail=0; check() { if eval "$2"; then echo "  PASS  $1"; else echo "  FAIL  $1"; fail=1; fi; }

# getValidator tuple: (status, nodeID, startingWeight, sentNonce, receivedNonce, weight, startTime, endTime)
status_of() { cast call "$VM_ADDR" "getValidator(bytes32)($VALIDATOR_T)" "$1" --rpc-url "$L1_RPC" | tup 1; }
weight_of() { cast call "$VM_ADDR" "getValidator(bytes32)($VALIDATOR_T)" "$1" --rpc-url "$L1_RPC" | tup 6; }
posowner_of() { cast call "$STAKING_MANAGER" "getStakingValidator(bytes32)($POS_INFO_T)" "$1" --rpc-url "$L1_RPC" | tup 1; }

echo "== P-Chain validators (subnet $SUBNET_ID) =="
vs=$(pchain platform.getCurrentValidators "{\"subnetID\":\"$SUBNET_ID\"}")
count=$(echo "$vs" | jq -r '.result.validators|length')
echo "$vs" | jq -r '.result.validators[] | "  nodeID=\(.nodeID) weight=\(.weight) validationID=\(.validationID)"'
check "P-Chain has 2 validators"            "[ '$count' = '2' ]"
check "P-Chain includes node1 ($NODE1_ID)"  "echo '$vs' | jq -e '.result.validators[]|select(.nodeID==\"$NODE1_ID\")' >/dev/null"

# node0's validationID from the P-Chain set (the one that isn't node1).
VID_NODE0=$(echo "$vs" | jq -r ".result.validators[]|select(.nodeID==\"$NODE_ID\").validationID")
H1=$(cb58_to_hex "$VID_NODE1"); H0=$(cb58_to_hex "$VID_NODE0")

echo "== ValidatorManager ($VM_ADDR) =="
owner=$(cast call "$VM_ADDR" 'owner()(address)' --rpc-url "$L1_RPC")
total=$(ucall "$VM_ADDR" 'l1TotalWeight()(uint64)' --rpc-url "$L1_RPC")
echo "  owner=$owner  l1TotalWeight=$total"
echo "  node1: status=$(status_of "$H1") weight=$(weight_of "$H1")   node0: status=$(status_of "$H0") weight=$(weight_of "$H0")"

check "VM owner == StakingManager (handoff)" "[ '$(lc "$owner")' = '$(lc "$STAKING_MANAGER")' ]"
check "node1 Active (status==2)"             "[ '$(status_of "$H1")' = '2' ]"
check "node1 weight == 20"                   "[ '$(weight_of "$H1")' = '20' ]"
check "node0 Active (status==2)"             "[ '$(status_of "$H0")' = '2' ]"
check "node0 weight == 100"                  "[ '$(weight_of "$H0")' = '100' ]"
check "l1TotalWeight == 120"                 "[ '$total' = '120' ]"

echo "== Origin: via staking, not conversion =="
o1=$(posowner_of "$H1"); o0=$(posowner_of "$H0")
echo "  node1 PoS owner=$o1   node0 PoS owner=$o0"
check "node1 PoS owner != 0 (came via StakingManager)" "[ '$(lc "$o1")' != '$ZERO_ADDR' ]"
check "node0 PoS owner == 0 (PoA-origin)"              "[ '$(lc "$o0")' = '$ZERO_ADDR' ]"

echo "== Handoff proven: PoAManager path reverts =="
if [ -n "${POA_ADDR:-}" ] && [ -n "${DEPLOYER_EVM:-}" ]; then
  if cast call --from "$DEPLOYER_EVM" "$POA_ADDR" 'transferValidatorManagerOwnership(address)' "$DEPLOYER_EVM" --rpc-url "$L1_RPC" >/dev/null 2>&1; then
    echo "  FAIL  PoAManager can still drive the VM"; fail=1
  else
    echo "  PASS  PoAManager transfer path reverts"
  fi
fi

echo "== L1 still producing + node1 in sync =="
# subnet-evm produces blocks on demand, so drive one tx to prove liveness under the new set.
b1=$(cast block-number --rpc-url "$L1_RPC")
cast send --rpc-url "$L1_RPC" --private-key "$DEPLOYER_PK" --value 0 "$DEPLOYER_EVM" >/dev/null 2>&1 || true
sleep 2; b2=$(cast block-number --rpc-url "$L1_RPC")
n1=$(cast block-number --rpc-url "$NODE1_URI/ext/bc/$BLOCKCHAIN_ID/rpc" 2>/dev/null || echo 0)
echo "  node0 block $b1 -> $b2 ; node1 block $n1"
check "L1 produces a block after a tx" "[ '$b2' -gt '$b1' ]"
check "node1 following the L1 chain (within 2 blocks)" "[ \$(( $b2 - $n1 )) -le 2 ] && [ \$(( $b2 - $n1 )) -ge -2 ]"

echo
[ "$fail" = "0" ] && say "PHASE 3 VERIFIED ✓" || die "phase 3 verification FAILED"
