#!/usr/bin/env bash
# watch.sh — live observability for chain/tx execution (poll-based).
# usage:
#   tools/watch.sh blocks [intervalSec]     # print each new block (number, #txs, gasUsed, baseFee)
#   tools/watch.sh tx <txhash> [timeoutSec] # wait until a tx is mined; print success/revert
source "$(dirname "${BASH_SOURCE[0]}")/_common.sh"
sub="${1:-}"; shift || true

case "$sub" in
  blocks)
    iv="${1:-2}"; last=-1
    echo "watching $(rpc) — Ctrl-C to stop"
    while true; do
      n=$(cast block-number --rpc-url "$(rpc)" 2>/dev/null || echo "$last")
      if [ "$n" != "$last" ] && [ "$n" -gt "$last" ] 2>/dev/null; then
        j=$(cast block "$n" --rpc-url "$(rpc)" --json)
        printf 'block %-8s txs=%-3s gasUsed=%-10s baseFee=%s\n' \
          "$n" "$(echo "$j" | jq -r '.transactions|length')" \
          "$(( $(echo "$j" | jq -r '.gasUsed') ))" "$(echo "$j" | jq -r '.baseFeePerGas // "-"')"
        last="$n"
      fi
      sleep "$iv"
    done
    ;;
  tx)
    H="${1:?usage: watch.sh tx <txhash> [timeoutSec]}"; to="${2:-60}"
    for i in $(seq 1 "$to"); do
      st=$(cast receipt --rpc-url "$(rpc)" "$H" status 2>/dev/null || true)
      if [ -n "$st" ]; then
        case "$st" in true|1|0x1) res=SUCCESS;; *) res=REVERTED;; esac
        echo "mined: status=$st ($res) in block $(cast receipt --rpc-url "$(rpc)" "$H" blockNumber)"
        exit 0
      fi
      sleep 1
    done
    die "tx $H not mined within ${to}s"
    ;;
  *) sed -n '2,6p' "${BASH_SOURCE[0]}"; exit 1;;
esac
