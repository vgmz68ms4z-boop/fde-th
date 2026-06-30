#!/usr/bin/env bash
# block.sh — block status / inspection.
# usage: tools/block.sh [block]            # block = number | 0xhash | latest (default)
#        tools/block.sh [block] <field>    # print a single field (e.g. timestamp, gasUsed, transactions)
#        tools/block.sh [block] --txs       # list tx hashes in the block
source "$(dirname "${BASH_SOURCE[0]}")/_common.sh"
ID="${1:-latest}"; FIELD="${2:-}"
case "$FIELD" in
  --txs) cast block --rpc-url "$(rpc)" "$ID" --json | jq -r '.transactions[]?';;
  "")    cast block --rpc-url "$(rpc)" "$ID";;
  *)     cast block --rpc-url "$(rpc)" "$ID" --json | jq -r ".${FIELD}";;
esac
