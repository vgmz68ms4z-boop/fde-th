#!/usr/bin/env bash
# Phase 2 — Step C. Configure + launch the ICM relayer (prebuilt binary, tmux session "relayer").
# Bidirectional (C-Chain <-> L1): both chains are source AND destination so the ICTT
# register handshake (L1->C) and token transfers (C->L1) both relay. The relayer embeds the
# signature-aggregator, so it must reach >=67% stake on BOTH signing subnets -> track both
# primary nodes. Dedicated relayer key, funded by transfers (C from ewoq, L1 from deployer).
source "$(dirname "$0")/_common.sh"
need C_BLOCKCHAIN_ID TELEPORTER_MESSENGER BLOCKCHAIN_ID SUBNET_ID L1_RPC

RELAYER_BIN=/opt/fde/repos/icm-services/build/icm-relayer
CFG="$WORK/run/relayer-config.json"
LOG="$WORK/run/relayer.log"
PRIMARY_SUBNET=11111111111111111111111111111111LpoYY
WS_BASE="${NODE_URI/http:/ws:}"   # http://host:port -> ws://host:port

# --- dedicated relayer key (idempotent) ---
if [ -z "${RELAYER_PK:-}" ]; then
  kp=$(cast wallet new --json)
  put_env RELAYER_PK  "$(echo "$kp" | jq -r '.[0].private_key')"
  put_env RELAYER_EVM "$(echo "$kp" | jq -r '.[0].address')"
  say "generated relayer key $RELAYER_EVM"
fi

# --- capture node identities (NodeID + staking IP); export node1 for the peer list ---
PEERS=""
for d in $(ls -d "$WORK"/run/networks/latest/NodeID-* | sort); do
  nid=$(basename "$d"); stake=$(jq -r '.stakingAddress' "$d/process.json")
  PEERS="$PEERS{\"id\":\"$nid\",\"ip\":\"$stake\"},"
  [ "$nid" != "$NODE_ID" ] && { put_env NODE1_ID "$nid"; put_env NODE1_STAKE "$stake"; }
done
PEERS="[${PEERS%,}]"
say "tracked peers: $PEERS"

# --- fund the relayer key on both chains (transfers; ~10 native each) ---
fund() { # fund <rpc> <pk> <label>
  local rpc=$1 pk=$2 label=$3
  if lt "$(cast balance "$RELAYER_EVM" --rpc-url "$rpc")" 1000000000000000000; then
    say "funding relayer on $label"
    cast send --rpc-url "$rpc" --private-key "$pk" --value 10000000000000000000 "$RELAYER_EVM" >/dev/null
  fi
}
fund "$C_RPC"  "$EWOQ_PK"     "C-Chain"
fund "$L1_RPC" "$DEPLOYER_PK" "L1"

# --- write the relayer config ---
mc="{\"$TELEPORTER_MESSENGER\":{\"message-format\":\"teleporter\",\"settings\":{\"reward-address\":\"$RELAYER_EVM\"}}}"
cat > "$CFG" <<JSON
{
  "log-level": "info",
  "storage-location": "$WORK/run/.icm-relayer-storage",
  "api-port": 8080,
  "metrics-port": 9090,
  "allow-private-ips": true,
  "p-chain-api": { "base-url": "$NODE_URI" },
  "info-api":    { "base-url": "$NODE_URI" },
  "manually-tracked-peers": $PEERS,
  "source-blockchains": [
    {
      "subnet-id": "$PRIMARY_SUBNET",
      "blockchain-id": "$C_BLOCKCHAIN_ID",
      "rpc-endpoint": { "base-url": "$C_RPC" },
      "ws-endpoint":  { "base-url": "$WS_BASE/ext/bc/C/ws" },
      "message-contracts": $mc
    },
    {
      "subnet-id": "$SUBNET_ID",
      "blockchain-id": "$BLOCKCHAIN_ID",
      "rpc-endpoint": { "base-url": "$L1_RPC" },
      "ws-endpoint":  { "base-url": "$WS_BASE/ext/bc/$BLOCKCHAIN_ID/ws" },
      "message-contracts": $mc
    }
  ],
  "destination-blockchains": [
    {
      "subnet-id": "$PRIMARY_SUBNET",
      "blockchain-id": "$C_BLOCKCHAIN_ID",
      "rpc-endpoint": { "base-url": "$C_RPC" },
      "account-private-key": "$RELAYER_PK"
    },
    {
      "subnet-id": "$SUBNET_ID",
      "blockchain-id": "$BLOCKCHAIN_ID",
      "rpc-endpoint": { "base-url": "$L1_RPC" },
      "account-private-key": "$RELAYER_PK"
    }
  ]
}
JSON
jq . "$CFG" >/dev/null || die "relayer config is not valid JSON"
say "wrote $CFG"

# --- (re)launch in tmux, tee logs ---
tmux kill-session -t relayer 2>/dev/null || true
: > "$LOG"
tmux new -d -s relayer "$RELAYER_BIN --config-file $CFG 2>&1 | tee $LOG"
say "relayer started in tmux session 'relayer' (log: run/relayer.log)"
