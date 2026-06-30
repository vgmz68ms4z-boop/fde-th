#!/usr/bin/env bash
# mint-native.sh — ADMIN: mint native gas token via the Native Minter precompile (0x02..01).
# Caller must be an admin/enabled minter (in this build: the deployer = genesis minter admin).
# Signer defaults to $DEPLOYER_PK; override with KEY=0x... or --key.
# usage: tools/mint-native.sh <to> <amountWei> [--key 0x..]
source "$(dirname "${BASH_SOURCE[0]}")/_common.sh"
TO="${1:?usage: mint-native.sh <to> <amountWei> [--key]}"
AMT="${2:?usage: mint-native.sh <to> <amountWei> [--key]}"; shift 2 || true
[ "${1:-}" = "--key" ] && { KEY="$2"; }
KEY="${KEY:-$(signer_key)}"; [ -n "$KEY" ] || die "no signer key"
echo "minting $AMT wei native to $TO via $NATIVE_MINTER ..."
cast send "$NATIVE_MINTER" 'mintNativeCoin(address,uint256)' "$TO" "$AMT" \
  --private-key "$KEY" --rpc-url "$(rpc)"
echo "new balance: $(cast balance "$TO" --rpc-url "$(rpc)") wei"
