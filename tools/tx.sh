#!/usr/bin/env bash
# tx.sh — transaction inspection (decoded transaction object).
# usage: tools/tx.sh <txhash> [field]
#        tools/tx.sh <txhash> --input   # show calldata + 4-byte selector
source "$(dirname "${BASH_SOURCE[0]}")/_common.sh"
H="${1:?usage: tx.sh <txhash> [field|--input]}"; FIELD="${2:-}"
case "$FIELD" in
  --input)
    data=$(cast tx --rpc-url "$(rpc)" "$H" input)
    echo "selector : ${data:0:10}"
    echo "calldata : $data";;
  "") cast tx --rpc-url "$(rpc)" "$H";;
  *)  cast tx --rpc-url "$(rpc)" "$H" "$FIELD";;
esac
