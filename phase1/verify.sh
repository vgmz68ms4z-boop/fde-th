#!/usr/bin/env bash
# Phase 1 verification — a REAL gate for the three "done when" criteria:
#   (1) the L1 is live and producing blocks,
#   (2) exactly one validator, in both P-Chain state and the ValidatorManager,
#   (3) the admin key controls the validator set (PoA ownership chain).
#
# Every criterion is ASSERTED: on any mismatch the script prints FAIL and exits 1.
# (The previous version only echo'd values with `|| true`, so it could never fail.)
#
# Phase 1 is a point-in-time PoA milestone. Phase 3 DELIBERATELY supersedes it —
# it hands ValidatorManager ownership to the StakingManager and registers a 2nd
# validator — so criteria (2) and (3) only hold against a Phase-1-state chain.
# If the chain has already advanced past Phase 1, this script detects it (owner no
# longer == PoAManager) and exits 2 with an explanation instead of a false PASS.
set -euo pipefail
source "$HOME/work/run/env.sh"
VID_CB58=${1:?usage: verify.sh <validationID-cb58>   # from platform.getCurrentValidators}

# CB58 (base58check, 4-byte checksum) -> 0x hex bytes32
VID=$(python3 - "$VID_CB58" <<'PY'
import sys
ALPH="123456789ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz"
s=sys.argv[1]; n=0
for c in s: n=n*58+ALPH.index(c)
b=n.to_bytes((n.bit_length()+7)//8,'big'); b=b'\x00'*(len(s)-len(s.lstrip('1')))+b
print('0x'+b[:-4].hex())
PY
)

fail=0
check(){ # <description> <test-expression...>
  if eval "${@:2}"; then echo "  PASS  $1"; else echo "  FAIL  $1"; fail=1; fi
}
lc(){ printf '%s' "$1" | tr '[:upper:]' '[:lower:]'; }

# ---- Phase-1-state guard: ValidatorManager must still be owned by the PoAManager ----
vm_owner=$(cast call "$VM_ADDR" 'owner()(address)' --rpc-url "$L1_RPC")
if [ "$(lc "$vm_owner")" != "$(lc "$POA_ADDR")" ]; then
  echo "NOTE: ValidatorManager.owner ($vm_owner) is not the PoAManager ($POA_ADDR)."
  echo "      The chain has advanced past Phase 1 (Phase 3 handed ownership to the"
  echo "      StakingManager $STAKING_MANAGER and added a 2nd validator)."
  echo "      Phase 1's single-validator/PoA gate is a point-in-time milestone; re-run"
  echo "      it from a fresh 'bash phase1/launch.sh'. See docs/PHASE3.md and REVIEW.md."
  exit 2
fi

echo "## (1) L1 is live and producing blocks"
pre=$(cast block-number --rpc-url "$L1_RPC")
cast send "$DEPLOYER_EVM" --value 1 --private-key "$DEPLOYER_PK" --rpc-url "$L1_RPC" >/dev/null
post=$(cast block-number --rpc-url "$L1_RPC")
echo "   block $pre -> $post (new block minted on demand)"
check "block height advanced on a tx" "[ \"$post\" -gt \"$pre\" ]"

echo "## (2) exactly one validator (P-Chain AND ValidatorManager agree)"
count=$(curl -s -X POST --data "{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"platform.getCurrentValidators\",\"params\":{\"subnetID\":\"$SUBNET_ID\"}}" -H 'content-type:application/json' "$NODE_URI/ext/bc/P" | jq -r '.result.validators|length')
echo "   P-Chain validator count: $count"
check "P-Chain reports exactly one validator" "[ \"$count\" = \"1\" ]"

tuple=$(cast call "$VM_ADDR" 'getValidator(bytes32)((uint8,bytes,uint64,uint64,uint64,uint64,uint64,uint64))' "$VID" --rpc-url "$L1_RPC")
status=$(printf '%s' "$tuple" | sed 's/[()]//g' | cut -d, -f1 | awk '{print $1}')
weight=$(printf '%s' "$tuple" | sed 's/[()]//g' | cut -d, -f6 | awk '{print $1}')
total=$(cast call "$VM_ADDR" 'l1TotalWeight()(uint64)' --rpc-url "$L1_RPC" | awk '{print $1}')
echo "   contract getValidator: status=$status weight=$weight ; l1TotalWeight=$total"
check "contract validator is Active (status==2)"        "[ \"$status\" = \"2\" ]"
check "contract validator weight == 100"                "[ \"$weight\" = \"100\" ]"
check "l1TotalWeight == 100 (single validator)"          "[ \"$total\" = \"100\" ]"

echo "## (3) admin key controls the validator set (PoA ownership chain)"
poa_owner=$(cast call "$POA_ADDR" 'owner()(address)' --rpc-url "$L1_RPC")
echo "   ValidatorManager.owner = $vm_owner (= PoAManager)"
echo "   PoAManager.owner       = $poa_owner (= admin/deployer key)"
check "ValidatorManager owned by PoAManager"             "[ \"$(lc "$vm_owner")\" = \"$(lc "$POA_ADDR")\" ]"
check "PoAManager owned by the admin key (deployer)"     "[ \"$(lc "$poa_owner")\" = \"$(lc "$DEPLOYER_EVM")\" ]"

# A non-owner calling the manager directly must revert OwnableUnauthorizedAccount (0x118cdaa7).
nonowner=$(cast call "$VM_ADDR" 'initiateValidatorRemoval(bytes32)' "$VID" --from 0x0000000000000000000000000000000000000001 --rpc-url "$L1_RPC" 2>&1 || true)
check "non-owner reverts OwnableUnauthorizedAccount (0x118cdaa7)" "printf '%s' \"$nonowner\" | grep -q 0x118cdaa7"

# The admin, acting THROUGH the PoAManager, passes both ownership gates — only the
# churn business rule stops this no-op removal (MaxChurnRateExceeded 0xdfae8801).
# Reaching the churn check proves ownership authority reached the manager.
adminpath=$(cast call "$POA_ADDR" 'initiateValidatorRemoval(bytes32)' "$VID" --from "$DEPLOYER_EVM" --rpc-url "$L1_RPC" 2>&1 || true)
check "admin via PoAManager passes ownership gates (reaches MaxChurnRateExceeded 0xdfae8801)" "printf '%s' \"$adminpath\" | grep -q 0xdfae8801"

echo
if [ "$fail" -eq 0 ]; then
  echo "PHASE 1 GATE: PASS"
else
  echo "PHASE 1 GATE: FAIL"; exit 1
fi
