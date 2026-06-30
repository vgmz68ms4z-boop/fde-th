#!/usr/bin/env bash
# Phase 1 verification — the three "done when" criteria.
set -euo pipefail
source "$HOME/work/run/env.sh"
VID_CB58=${1:?usage: verify.sh <validationID-cb58>}   # from platform.getCurrentValidators
VID=$(python3 - "$VID_CB58" <<'PY'
import sys
ALPH="123456789ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz"
s=sys.argv[1]; n=0
for c in s: n=n*58+ALPH.index(c)
b=n.to_bytes((n.bit_length()+7)//8,'big'); b=b'\x00'*(len(s)-len(s.lstrip('1')))+b
print('0x'+b[:-4].hex())
PY
)

echo "## (1) L1 live + producing blocks"
pre=$(cast block-number --rpc-url "$L1_RPC")
cast send "$DEPLOYER_EVM" --value 1 --private-key "$DEPLOYER_PK" --rpc-url "$L1_RPC" >/dev/null
echo "   block $pre -> $(cast block-number --rpc-url "$L1_RPC")  (new block minted on demand)"

echo "## (2) exactly one validator"
echo -n "   P-chain: "; curl -s -X POST --data "{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"platform.getCurrentValidators\",\"params\":{\"subnetID\":\"$SUBNET_ID\"}}" -H 'content-type:application/json' "$NODE_URI/ext/bc/P" | jq -c '{count:(.result.validators|length)}'
echo "   contract getValidator: $(cast call "$VM_ADDR" 'getValidator(bytes32)((uint8,bytes,uint64,uint64,uint64,uint64,uint64,uint64))' "$VID" --rpc-url "$L1_RPC")  (status 2=Active, weight 100)"
echo "   contract L1TotalWeight: $(cast call "$VM_ADDR" 'l1TotalWeight()(uint64)' --rpc-url "$L1_RPC")"

echo "## (3) admin key controls the validator set"
echo "   ValidatorManager.owner = $(cast call "$VM_ADDR" 'owner()(address)' --rpc-url "$L1_RPC")  (= PoAManager)"
echo "   PoAManager.owner       = $(cast call "$POA_ADDR" 'owner()(address)' --rpc-url "$L1_RPC")  (= admin key)"
echo "   non-owner -> VM.initiateValidatorRemoval (expect OwnableUnauthorizedAccount 0x118cdaa7):"
cast call "$VM_ADDR" 'initiateValidatorRemoval(bytes32)' "$VID" --from 0x0000000000000000000000000000000000000001 --rpc-url "$L1_RPC" 2>&1 | grep -o '0x118cdaa7' || true
echo "   admin via PoAManager (expect NOT ownership; MaxChurnRateExceeded 0xdfae8801 = passed both owner gates):"
cast call "$POA_ADDR" 'initiateValidatorRemoval(bytes32)' "$VID" --from "$DEPLOYER_EVM" --rpc-url "$L1_RPC" 2>&1 | grep -o '0xdfae8801' || true
