#!/usr/bin/env bash
# logs.sh — read event logs, from a tx or via an eth_getLogs query.
# usage:
#   tools/logs.sh tx <txhash>                                  # logs emitted by a tx
#   tools/logs.sh query [--address A] [--from N] [--to M|latest] [--topic0 0x..]
#   (optionally decode a known signature: append --sig 'Event(type,...)' to either mode)
source "$(dirname "${BASH_SOURCE[0]}")/_common.sh"
sub="${1:-}"; shift || true

decode_hint() { [ -n "${SIG:-}" ] && echo "  (topic0 for $SIG = $(cast keccak "$(echo "$SIG" | tr -d ' ')"))"; }

case "$sub" in
  tx)
    H="${1:?usage: logs.sh tx <txhash>}"
    cast receipt "$H" --rpc-url "$(rpc)" --json | jq '.logs[] | {address, topics, data, logIndex}'
    ;;
  query)
    ADDR=""; FROM="0x0"; TO="latest"; T0=""
    while [ $# -gt 0 ]; do case "$1" in
      --address) ADDR="$2"; shift 2;;
      --from)    FROM=$(dec2hex "$2"); shift 2;;
      --to)      [ "$2" = latest ] && TO=latest || TO=$(dec2hex "$2"); shift 2;;
      --topic0)  T0="$2"; shift 2;;
      --sig)     T0=$(cast keccak "$(echo "$2" | tr -d ' ')"); shift 2;;
      *) die "unknown arg $1";; esac; done
    filt=$(jq -nc --arg a "$ADDR" --arg f "$FROM" --arg t "$TO" --arg t0 "$T0" \
      '{fromBlock:$f, toBlock:$t} + (if $a!="" then {address:$a} else {} end) + (if $t0!="" then {topics:[$t0]} else {} end)')
    ljson eth_getLogs "[$filt]" | jq '.result[]? | {address, topics, data, blockNumber, transactionHash}'
    ;;
  *) sed -n '2,8p' "${BASH_SOURCE[0]}"; exit 1;;
esac
