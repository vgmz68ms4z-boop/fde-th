#!/usr/bin/env bash
# balance.sh — native balance + nonce of an address on the L1.
# usage: tools/balance.sh <address>   (defaults to $DEPLOYER_EVM if omitted)
source "$(dirname "${BASH_SOURCE[0]}")/_common.sh"
ADDR="${1:-${DEPLOYER_EVM:-}}"
[ -n "$ADDR" ] || die "usage: balance.sh <address>"
wei=$(cast balance "$ADDR" --rpc-url "$(rpc)")
echo "address: $ADDR"
echo "balance: $wei wei ($(cast from-wei "$wei") native)"
echo "nonce  : $(cast nonce "$ADDR" --rpc-url "$(rpc)")"
