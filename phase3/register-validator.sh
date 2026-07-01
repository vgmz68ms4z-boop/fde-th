#!/usr/bin/env bash
# Phase 3 — Step D. Register node1 through the staking flow (the L1<->P warp round trip).
#   leg A: registerl1 -mode initiate  (stake -> signed RegisterL1Validator message)
#   ---  : platform-cli l1 register-validator  (RegisterL1ValidatorTx on the P-Chain)
#   leg B: registerl1 -mode complete  (P-Chain ack -> completeValidatorRegistration)
# Idempotent: registerl1 checkpoints to run/phase3-state.json and resumes per leg. Time-bounded by
# the 1-day registrationExpiry. NOTE: re-running after a successful P-Chain tx will re-issue it;
# if leg A is already checkpointed, skip straight to leg B.
source "$(dirname "$0")/_common.sh"
need STAKER_PK STAKING_MANAGER VM_ADDR NODE1_ID SUBNET_ID L1_RPC NODE_URI PLATFORM
STATE="$WORK/run/phase3-state.json"
ICM="${ICM_SERVICES_DIR:-$WORK/icm-services}"
BIN="$WORK/run/registerl1"
ACK_MODE="${ACK_MODE:-subnet}"   # subnet = correct (L1 verifies P-Chain-sourced warp vs its OWN subnet set, config.go:234); primary = fallback. See PHASE3.md leg D

# --- node1 BLS pubkey + PoP (from its own info endpoint; persisted) ---
node1_uri="${NODE1_URI:-}"
if [ -z "$node1_uri" ]; then
  d=$(ls -d "$WORK"/run/networks/latest/"$NODE1_ID" 2>/dev/null || true)
  [ -n "$d" ] || die "cannot locate node1 dir for $NODE1_ID; set NODE1_URI"
  node1_uri=$(jq -r '.uri' "$d/process.json")
fi
info=$(curl -s -X POST --data '{"jsonrpc":"2.0","id":1,"method":"info.getNodeID","params":{}}' -H 'content-type:application/json' "$node1_uri/ext/info")
got_id=$(echo "$info" | jq -r '.result.nodeID')
[ "$got_id" = "$NODE1_ID" ] || die "info.getNodeID at $node1_uri returned $got_id, expected $NODE1_ID"
NODE1_BLS_PUB=$(echo "$info" | jq -r '.result.nodePOP.publicKey')
NODE1_POP=$(echo "$info" | jq -r '.result.nodePOP.proofOfPossession')
put_env NODE1_BLS_PUB "$NODE1_BLS_PUB"; put_env NODE1_POP "$NODE1_POP"
say "node1 BLS=$NODE1_BLS_PUB"

# --- build registerl1 into the pinned icm-services module (idempotent) ---
mkdir -p "$ICM/cmd/registerl1"
cp "$P3_DIR/registerl1/main.go" "$P3_DIR/registerl1/flags.go" "$ICM/cmd/registerl1/"
say "building registerl1 -> $BIN"
( cd "$ICM" && go build -buildvcs=false -o "$BIN" ./cmd/registerl1 )

stage=$( [ -f "$STATE" ] && jq -r '.stage // ""' "$STATE" || echo "" )

# --- leg A: initiate on the L1, aggregate with the subnet ---
if [ "$stage" = "completed" ]; then
  say "checkpoint stage=completed — nothing to do"; exit 0
fi
say "leg A: initiateValidatorRegistration (stake $STAKE_VALUE)"
OUT=$("$BIN" -mode initiate -state "$STATE" \
  -l1-rpc "$L1_RPC" -key "$STAKER_PK" -staking-manager "$STAKING_MANAGER" -vm "$VM_ADDR" \
  -node-id "$NODE1_ID" -bls-pub "$NODE1_BLS_PUB" -subnet-id "$SUBNET_ID" \
  -pchain-rpc "$NODE_URI" -value "$STAKE_VALUE")
echo "$OUT"
SIGNED=$(printf '%s\n' "$OUT" | sed -n 's/^SIGNED_REGISTER_MESSAGE=//p')
[ -n "$SIGNED" ] || die "leg A produced no SIGNED_REGISTER_MESSAGE"

# --- P-Chain: RegisterL1ValidatorTx (ewoq pays the validator balance) ---
# Idempotency: skip if node1 is already a P-Chain validator (a prior run issued it). NOTE: on an
# idle P-Chain the tx can fail warp verification ("NumFilteredValidators (0)") because the preferred
# block's proposerVM PChainHeight lags below the conversion height — advance a few P-Chain blocks
# (e.g. `platform subnet create`) so the tip references the height where the L1 set is populated.
if curl -s -X POST --data "{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"platform.getCurrentValidators\",\"params\":{\"subnetID\":\"$SUBNET_ID\"}}" -H 'content-type:application/json' "$NODE_URI/ext/bc/P" | jq -e --arg n "$NODE1_ID" '.result.validators[]|select(.nodeID==$n)' >/dev/null; then
  say "node1 already a P-Chain validator — skipping RegisterL1ValidatorTx"
else
  say "P-Chain: register-validator (--rpc-url $NODE_URI, local network auto-detected)"
  "$PLATFORM" l1 register-validator --message "$SIGNED" --pop "$NODE1_POP" --balance 1 \
    --rpc-url "$NODE_URI" --key-name ewoq --allow-insecure-http
fi

# --- leg B: complete on the L1 with the P-Chain ack ---
say "leg B: completeValidatorRegistration (ack-mode=$ACK_MODE)"
"$BIN" -mode complete -state "$STATE" \
  -l1-rpc "$L1_RPC" -key "$STAKER_PK" -staking-manager "$STAKING_MANAGER" -vm "$VM_ADDR" \
  -node-id "$NODE1_ID" -bls-pub "$NODE1_BLS_PUB" -subnet-id "$SUBNET_ID" -ack-mode "$ACK_MODE"

VALIDATION_ID_NODE1=$(jq -r '.validationID' "$STATE")
put_env VALIDATION_ID_NODE1 "$VALIDATION_ID_NODE1"
say "Step D done. node1 validationID=$VALIDATION_ID_NODE1 — run phase3/verify.sh"
