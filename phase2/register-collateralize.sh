#!/usr/bin/env bash
# Phase 2 — Step D. Register the remote with the home (L1->C, relayed) and collateralize it.
#   1. NativeTokenRemote.registerWithHome  (L1) -> relayer delivers RegisterRemote to the home (C)
#   2. poll home until registered && collateralNeeded>0
#   3. ewoq: approve + addCollateral(collateralNeeded)  (C)
#   4. poll until collateralNeeded==0  (sends are now unblocked on the home)
source "$(dirname "$0")/_common.sh"
need NATIVE_REMOTE ERC20_HOME CASH_TOKEN BLOCKCHAIN_ID DEPLOYER_PK L1_RPC

L1_BID_HEX=$(cb58_to_hex "$BLOCKCHAIN_ID")
ZERO=0x0000000000000000000000000000000000000000

# Read (registered, collateralNeeded) from the home, robust to foundry's tuple/annotation output.
home_settings() {
  cast call "$ERC20_HOME" \
    'getRemoteTokenTransferrerSettings(bytes32,address)((bool,uint256,uint256,bool))' \
    "$L1_BID_HEX" "$NATIVE_REMOTE" --rpc-url "$C_RPC" \
    | sed 's/\[[^]]*\]//g; s/[(),]/ /g' | tr '\n' ' '
}

say "1) registerWithHome (L1, zero fee)"
cast send "$NATIVE_REMOTE" 'registerWithHome((address,uint256))' "($ZERO,0)" \
  --private-key "$DEPLOYER_PK" --rpc-url "$L1_RPC" >/dev/null

say "2) waiting for relayer to deliver RegisterRemote to the home (C-Chain)..."
COLLATERAL=
for i in $(seq 1 60); do
  set -- $(home_settings)
  if [ "${1:-}" = "true" ] && [ -n "${2:-}" ] && [ "${2}" != "0" ]; then
    COLLATERAL=$2; say "   registered ✓  collateralNeeded=$COLLATERAL"; break
  fi
  sleep 2
done
[ -n "$COLLATERAL" ] || die "home did not register the remote within timeout (check relayer log)"

say "3) ewoq approve + addCollateral($COLLATERAL) on the home (C-Chain)"
cast send "$CASH_TOKEN" 'approve(address,uint256)' "$ERC20_HOME" "$COLLATERAL" \
  --private-key "$EWOQ_PK" --rpc-url "$C_RPC" >/dev/null
cast send "$ERC20_HOME" 'addCollateral(bytes32,address,uint256)' "$L1_BID_HEX" "$NATIVE_REMOTE" "$COLLATERAL" \
  --private-key "$EWOQ_PK" --rpc-url "$C_RPC" >/dev/null

say "4) confirming collateralNeeded==0"
for i in $(seq 1 10); do
  set -- $(home_settings)
  [ "${2:-x}" = "0" ] && { say "   fully collateralized ✓"; exit 0; }
  sleep 1
done
die "collateralNeeded did not reach 0 (got: $(home_settings))"
