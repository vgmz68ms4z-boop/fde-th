#!/usr/bin/env bash
# Phase 3 — Step C. Fund a dedicated staker by BRIDGING cash -> native (the token's 3rd role).
#   Generates a staker key (idempotent), then reuses phase2/bridge.sh to deliver FUND_VALUE
#   (= 100 stake + gas headroom) of native to it. Persists STAKER_PK / STAKER_EVM.
source "$(dirname "$0")/_common.sh"
need L1_RPC

if [ -z "${STAKER_PK:-}" ]; then
  kp=$(cast wallet new --json)
  put_env STAKER_PK  "$(echo "$kp" | jq -r '.[0].private_key')"
  put_env STAKER_EVM "$(echo "$kp" | jq -r '.[0].address')"
  say "generated staker key $STAKER_EVM"
else
  say "STAKER_PK already set ($STAKER_EVM) — reusing"
fi

bal=$(cast balance "$STAKER_EVM" --rpc-url "$L1_RPC")
if [ "$(echo "$bal >= $STAKE_VALUE" | bc)" = "1" ]; then
  say "staker already funded (L1 native balance $bal >= stake $STAKE_VALUE) — skipping bridge"
  exit 0
fi

say "bridging $FUND_VALUE cash -> native to staker $STAKER_EVM (blocks until the relayer mints)"
"$WORK/phase2/bridge.sh" "$STAKER_EVM" "$FUND_VALUE"

bal=$(cast balance "$STAKER_EVM" --rpc-url "$L1_RPC")
[ "$(echo "$bal >= $STAKE_VALUE" | bc)" = "1" ] || die "staker underfunded after bridge: $bal < $STAKE_VALUE"
say "Step C done. staker $STAKER_EVM L1 native balance = $bal"
