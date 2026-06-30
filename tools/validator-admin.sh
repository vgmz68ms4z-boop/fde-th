#!/usr/bin/env bash
# validator-admin.sh — ADMIN: drive the PoA validator set through the PoAManager (onlyOwner).
# Signer must be the PoAManager owner (admin key); defaults to $DEPLOYER_PK.
#
# These submit the L1-side *initiate* step (and emit a Warp message). Completing a
# registration/removal/weight change is a P-Chain round trip (RegisterL1ValidatorTx /
# SetL1ValidatorWeightTx via platform-cli, then the complete* call with the P-Chain's
# acknowledgement Warp message) — see docs/ for the full flow. initiateValidatorRemoval /
# WeightUpdate on the sole validator will revert with MaxChurnRateExceeded (expected).
#
# usage:
#   tools/validator-admin.sh owner
#   tools/validator-admin.sh remove   <validationID-cb58>
#   tools/validator-admin.sh weight   <validationID-cb58> <newWeight>
#   tools/validator-admin.sh register <NodeID-..|0xnodeIdHex> <0xblsPubHex> <weight> [ownerAddr]
source "$(dirname "${BASH_SOURCE[0]}")/_common.sh"
need POA_ADDR
KEY="${KEY:-$(signer_key)}"; [ -n "$KEY" ] || die "no signer key (set DEPLOYER_PK or KEY)"
sub="${1:-}"; shift || true

case "$sub" in
  owner)
    echo "PoAManager.owner      : $(cast call "$POA_ADDR" 'owner()(address)' --rpc-url "$(rpc)")"
    [ -n "${VM_ADDR:-}" ] && echo "ValidatorManager.owner: $(cast call "$VM_ADDR" 'owner()(address)' --rpc-url "$(rpc)") (should be PoAManager)"
    ;;
  remove)
    vid=$(cb58_to_hex "${1:?validationID}")
    cast send "$POA_ADDR" 'initiateValidatorRemoval(bytes32)' "$vid" --private-key "$KEY" --rpc-url "$(rpc)"
    ;;
  weight)
    vid=$(cb58_to_hex "${1:?validationID}"); w="${2:?newWeight}"
    cast send "$POA_ADDR" 'initiateValidatorWeightUpdate(bytes32,uint64)' "$vid" "$w" --private-key "$KEY" --rpc-url "$(rpc)"
    ;;
  register)
    nid="${1:?NodeID}"; bls="${2:?blsPubHex}"; w="${3:?weight}"; owner="${4:-${DEPLOYER_EVM:?ownerAddr}}"
    case "$nid" in NodeID-*|[!0]*) [ "${nid:0:2}" = 0x ] || nid=$(cb58_to_hex "$nid");; esac
    # PChainOwner = (uint32 threshold, address[] addresses); use threshold 1 + owner for both.
    po="(1,[$owner])"
    cast send "$POA_ADDR" \
      'initiateValidatorRegistration(bytes,bytes,(uint32,address[]),(uint32,address[]),uint64)' \
      "$nid" "$bls" "$po" "$po" "$w" --private-key "$KEY" --rpc-url "$(rpc)"
    ;;
  *) sed -n '2,20p' "${BASH_SOURCE[0]}"; exit 1;;
esac
