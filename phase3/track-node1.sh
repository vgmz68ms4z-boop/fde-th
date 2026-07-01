#!/usr/bin/env bash
# Phase 3 — Step 0. Make node1 track the L1 subnet by restarting ONLY node1 (no
# network-wide bounce, node0 stays up). Then refresh node1's now-changed staking
# address everywhere it is pinned (run/env.sh, the sig-aggregator peer list, the
# relayer peer list) and bounce those two services.
#
# Why single-node: node0 is the sole subnet signer for the L1->P initiate leg and one
# of two primary signers for the P->L1 ack; bouncing it is unsafe and unnecessary.
# Why the refresh: ReuseDynamicPorts only preserves node1's HTTP/RPC port — its
# STAKING port still churns, and that staking IP is what the sig-aggregator/relayer use
# to reach node1 for warp signatures (the ack needs 67% of primary = BOTH nodes).
set -euo pipefail
source "$(dirname "$0")/../phase2/_common.sh"   # loads run/env.sh + put_env + die/say
need NODE_ID NODE1_ID SUBNET_ID

NET_DIR="$(cd "$WORK/run/networks/latest" && pwd)"   # resolve the 'latest' symlink
ICM="${ICM_SERVICES_DIR:-$WORK/icm-services}"        # pinned module copy (same as initl1)
BIN="$WORK/run/track-node1"
HEALTH_TIMEOUT="${HEALTH_TIMEOUT:-5m}"

# --- 1) build the Go helper into the pinned icm-services module (idempotent) ---
[ -d "$ICM" ] || die "icm-services module copy not found at $ICM (set ICM_SERVICES_DIR)"
mkdir -p "$ICM/cmd/track-node1"
cp "$(dirname "$0")/track-node1/main.go" "$ICM/cmd/track-node1/main.go"
say "building track-node1 -> $BIN"
( cd "$ICM" && go build -buildvcs=false -o "$BIN" ./cmd/track-node1 )

# --- 2) restart node1 onto the subnet; capture the refreshed staking addr/uri ---
say "restarting node1 ($NODE1_ID) onto subnet $SUBNET_ID (node0 untouched)"
OUT="$("$BIN" -network-dir "$NET_DIR" -node-id "$NODE1_ID" -subnet-id "$SUBNET_ID" \
        -health-timeout "$HEALTH_TIMEOUT")"
echo "$OUT"
NEW_STAKE="$(printf '%s\n' "$OUT" | sed -n 's/^NODE1_STAKE=//p')"
NEW_URI="$(printf '%s\n' "$OUT" | sed -n 's/^NODE1_URI=//p')"
[ -n "$NEW_STAKE" ] || die "track-node1 did not report NODE1_STAKE"
put_env NODE1_STAKE "$NEW_STAKE"
put_env NODE1_URI   "$NEW_URI"
say "node1 staking addr is now $NEW_STAKE"

# --- 3) refresh the standalone sig-aggregator peer list (both nodes) + restart it ---
# The phase3 registerl1 tool aggregates against this aggregator (port 8090). The P->L1
# ack needs both primary validators, so both peers must be listed with current IPs.
SIGAGG_CFG="$WORK/run/sigagg-config.json"
if [ -f "$SIGAGG_CFG" ]; then
  say "refreshing $SIGAGG_CFG peers (node0 + node1, current staking IPs)"
  PEERS="[$(for d in $(ls -d "$WORK"/run/networks/latest/NodeID-* | sort); do
        nid=$(basename "$d"); ip=$(jq -r '.stakingAddress' "$d/process.json")
        printf '{"id":"%s","ip":"%s"},' "$nid" "$ip"; done | sed 's/,$//')]"
  tmp="$(mktemp)"
  jq --argjson peers "$PEERS" '."manually-tracked-peers" = $peers' "$SIGAGG_CFG" > "$tmp"
  mv "$tmp" "$SIGAGG_CFG"
  jq . "$SIGAGG_CFG" >/dev/null || die "sigagg config is not valid JSON"
  # (Re)launch via kill-session + new -d (the sigagg pane runs the bare binary, so `send-keys C-c`
  # would exit the pane and drop the session — mirror start-relayer.sh's robust pattern instead.)
  SIGAGG_BIN=/opt/fde/repos/icm-services/build/signature-aggregator
  say "(re)launching tmux session 'sigagg'"
  tmux kill-session -t sigagg 2>/dev/null || true
  : > "$WORK/run/sigagg.log"
  tmux new -d -s sigagg "$SIGAGG_BIN --config-file $SIGAGG_CFG 2>&1 | tee $WORK/run/sigagg.log"
else
  say "WARN: $SIGAGG_CFG not found — generate it (both peers + L1 subnet) before step D"
fi

# --- 4) refresh the relayer peer list (it tracks node1 by staking IP) ---
# start-relayer.sh re-discovers peers from process.json and rewrites/relaunches the relayer.
if [ -x "$WORK/phase2/start-relayer.sh" ]; then
  say "refreshing relayer (re-running phase2/start-relayer.sh to pick up node1's new IP)"
  "$WORK/phase2/start-relayer.sh"
else
  say "WARN: phase2/start-relayer.sh not found — refresh the relayer peer list manually"
fi

# --- 5) verification hints (gate before proceeding to step A) ---
cat <<EOF

>> step 0 done. Verify before continuing:
   - node0 still up + L1 producing:   cast block-number --rpc-url "\$L1_RPC"
   - node1 tracks the subnet:         platform-cli ... getCurrentValidators (node1 connected)
   - node1 bootstrapped the L1 chain: curl -s "$NEW_URI/ext/health" | jq .healthy
   - sigagg quorum on subnet+primary: check run/sigagg.log / run/relayer.log for connected stake
EOF
