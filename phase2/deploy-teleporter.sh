#!/usr/bin/env bash
# Phase 2 — Step A. Deploy TeleporterMessenger (Nick's keyless method) + TeleporterRegistry
# on BOTH the C-Chain and the L1, using LOCAL pinned fixtures + offline-compiled bytecode
# (no GitHub downloads — satisfies the no-external-sources constraint).
#
#   C-Chain ops funded by ewoq; L1 ops by the dedicated deployer (transfers, never mint).
#
# Writes TELEPORTER_MESSENGER, REGISTRY_C, REGISTRY_L1, C_RPC, C_BLOCKCHAIN_ID to run/env.sh.
source "$(dirname "$0")/_common.sh"

KEYLESS=$(cat "$TP_FIXTURES/UniversalTeleporterDeployerAddress.txt")
MESSENGER=$(cat "$TP_FIXTURES/UniversalTeleporterMessengerContractAddress.txt")
RAW_TX=$(cat "$TP_FIXTURES/UniversalTeleporterDeployerTransaction.txt")
REGISTRY_BYTECODE=$(bytecode_of TeleporterRegistry)
GAS_REQUIRED=10000000000000000000   # 1e19 wei (4M gas * 2500 gwei) — from deployment_utils.go

[ -n "$REGISTRY_BYTECODE" ] && [ "$REGISTRY_BYTECODE" != "null" ] || die "TeleporterRegistry bytecode missing (run forge build in contracts/)"

# Deploy the universal TeleporterMessenger at its fixed address via the pre-signed tx.
deploy_messenger() {
  local rpc=$1 funder_pk=$2 label=$3
  say "[$label] TeleporterMessenger @ $MESSENGER"
  if [ "$(cast codesize "$MESSENGER" --rpc-url "$rpc")" != "0" ]; then
    say "  already deployed — skipping"; return 0
  fi
  local nonce; nonce=$(cast nonce "$KEYLESS" --rpc-url "$rpc")
  [ "$nonce" = "0" ] || die "keyless deployer $KEYLESS nonce=$nonce (expected 0) on $label"
  local bal; bal=$(cast balance "$KEYLESS" --rpc-url "$rpc")
  if lt "$bal" "$GAS_REQUIRED"; then
    local need; need=$(echo "$GAS_REQUIRED - $bal" | bc)
    say "  funding keyless deployer with $need wei"
    cast send --rpc-url "$rpc" --private-key "$funder_pk" --value "$need" "$KEYLESS" >/dev/null
  fi
  say "  publishing pre-signed deployment tx"
  cast publish --rpc-url "$rpc" "$RAW_TX" >/dev/null
  [ "$(cast codesize "$MESSENGER" --rpc-url "$rpc")" != "0" ] || die "messenger has no code after publish on $label"
  say "  deployed ✓"
}

# Deploy a TeleporterRegistry seeded with version 1 -> messenger, return its address.
deploy_registry() {
  local rpc=$1 deployer_pk=$2 label=$3
  local args; args=$(cast abi-encode "constructor((uint256,address)[])" "[(1, $MESSENGER)]"); args=${args:2}
  local res; res=$(cast send --private-key "$deployer_pk" --rpc-url "$rpc" --json --create "0x${REGISTRY_BYTECODE#0x}${args}")
  local status; status=$(echo "$res" | jq -r .status)
  [ "$status" = "0x1" ] || die "registry deploy failed on $label (status $status)"
  local addr; addr=$(echo "$res" | jq -r .contractAddress)
  local lv; lv=$(cast call "$addr" 'latestVersion()(uint256)' --rpc-url "$rpc")
  [ "$lv" = "1" ] || die "registry latestVersion=$lv (expected 1) on $label"
  echo "$addr"
}

say "C-Chain RPC: $C_RPC"
deploy_messenger "$C_RPC"  "$EWOQ_PK"     "C-Chain"
deploy_messenger "$L1_RPC" "$DEPLOYER_PK" "L1"

say "[C-Chain] TeleporterRegistry"
REGISTRY_C=$(deploy_registry "$C_RPC" "$EWOQ_PK" "C-Chain")
say "  @ $REGISTRY_C"
say "[L1] TeleporterRegistry"
REGISTRY_L1=$(deploy_registry "$L1_RPC" "$DEPLOYER_PK" "L1")
say "  @ $REGISTRY_L1"

# Discover the C-Chain blockchain ID (avalanche CB58, != EVM chainId).
C_BLOCKCHAIN_ID=$(curl -s -X POST --data '{"jsonrpc":"2.0","id":1,"method":"info.getBlockchainID","params":{"alias":"C"}}' -H 'content-type:application/json' "$NODE_URI/ext/info" | jq -r '.result.blockchainID')

put_env C_RPC "$C_RPC"
put_env C_BLOCKCHAIN_ID "$C_BLOCKCHAIN_ID"
put_env TELEPORTER_MESSENGER "$MESSENGER"
put_env REGISTRY_C "$REGISTRY_C"
put_env REGISTRY_L1 "$REGISTRY_L1"

say "done. messenger=$MESSENGER  registryC=$REGISTRY_C  registryL1=$REGISTRY_L1  cBID=$C_BLOCKCHAIN_ID"
