#!/usr/bin/env bash
# Phase 1 — deploy validator-manager contracts at the precomputed deployer nonces.
# Order: ValidatorManager(0, linked to lib@1) -> ValidatorMessages(1) -> PoAManager(2).
set -euo pipefail
source "$HOME/work/run/env.sh"
cd "$HOME/work/contracts"
export FOUNDRY_DISABLE_NIGHTLY_WARNING=1

dep() { forge create "$1" --private-key "$DEPLOYER_PK" --rpc-url "$L1_RPC" --broadcast "${@:2}" 2>/dev/null | awk '/Deployed to:/{print $NF}'; }

[ "$(cast nonce "$DEPLOYER_EVM" --rpc-url "$L1_RPC" 2>/dev/null)" = "0" ] || { echo "deployer nonce != 0 (fresh chain expected)"; exit 1; }

VM=$(dep icm-contracts/avalanche/validator-manager/ValidatorManager.sol:ValidatorManager \
  --libraries "icm-contracts/avalanche/validator-manager/ValidatorMessages.sol:ValidatorMessages:$LIB_ADDR" \
  --constructor-args 0)
LIB=$(dep icm-contracts/avalanche/validator-manager/ValidatorMessages.sol:ValidatorMessages)
POA=$(dep icm-contracts/avalanche/validator-manager/PoAManager.sol:PoAManager \
  --constructor-args "$DEPLOYER_EVM" "$VM_ADDR")

echo "ValidatorManager : $VM   (expected $VM_ADDR)"
echo "ValidatorMessages: $LIB  (expected $LIB_ADDR)"
echo "PoAManager       : $POA  (expected $POA_ADDR)"
[ "$VM" = "$VM_ADDR" ] && [ "$LIB" = "$LIB_ADDR" ] && [ "$POA" = "$POA_ADDR" ] && echo "ADDRESS MATCH OK" || { echo "ADDRESS MISMATCH"; exit 1; }
echo "PoAManager owner = $(cast call "$POA_ADDR" 'owner()(address)' --rpc-url "$L1_RPC")  (expect deployer $DEPLOYER_EVM)"
