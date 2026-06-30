#!/usr/bin/env bash
# send.sh — send a transaction (native transfer, or a contract function call).
# Signer defaults to $DEPLOYER_PK; override with KEY=0x... or --key.
# usage:
#   tools/send.sh <to> --value <wei>                              # native transfer
#   tools/send.sh <to> --sig 'fn(type,..)' [args...] [--value w]  # contract call
# examples:
#   tools/send.sh 0xRecipient --value 1000000000000000000
#   tools/send.sh $VM_ADDR --sig 'initiateValidatorRemoval(bytes32)' 0x<vid>
source "$(dirname "${BASH_SOURCE[0]}")/_common.sh"
TO="${1:?usage: send.sh <to> [--value wei] [--sig 'fn(..)' args...]}"; shift
VAL=0; SIG=""; ARGS=(); KEYARG=""
while [ $# -gt 0 ]; do case "$1" in
  --value) VAL="$2"; shift 2;;
  --key)   KEYARG="$2"; shift 2;;
  --sig)   SIG="$2"; shift 2;;
  *)       ARGS+=("$1"); shift;;
esac; done
KEY="${KEYARG:-$(signer_key)}"; [ -n "$KEY" ] || die "no signer key (set DEPLOYER_PK or --key)"
if [ -n "$SIG" ]; then
  cast send "$TO" "$SIG" "${ARGS[@]}" --value "$VAL" --private-key "$KEY" --rpc-url "$(rpc)"
else
  cast send "$TO" --value "$VAL" --private-key "$KEY" --rpc-url "$(rpc)"
fi
