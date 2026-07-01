#!/usr/bin/env bash
# Phase 2 — Step E. GATE: prove an L1 tx pays its gas from a *bridged* balance.
#   1. fresh payee P with 0 native (no genesis alloc, never minted to)
#   2. bridge cash C-Chain -> native L1 to P   (P's only source of native)
#   3. P sends an L1 tx -> gas is debited from that bridged balance
# Cross-checks the bridge accounting (minted == bridged == cash locked; collateralized).
source "$(dirname "$0")/_common.sh"
need ERC20_HOME NATIVE_REMOTE CASH_TOKEN INITIAL_RESERVE_IMBALANCE L1_RPC

AMT=5000000000000000000        # bridge 5 cash -> 5 native
V=1000000000000000000          # payee then spends 1 native (+gas)
SINK=0x000000000000000000000000000000000000dEaD
to_dec() { case "$1" in 0x*) cast to-dec "$1";; *) echo "$1";; esac; }

# 1) fresh payee
kp=$(cast wallet new --json)
PAYEE=$(echo "$kp" | jq -r '.[0].address'); PAYEE_PK=$(echo "$kp" | jq -r '.[0].private_key')
say "fresh payee $PAYEE"
[ "$(cast balance "$PAYEE" --rpc-url "$L1_RPC")" = "0" ] || die "payee not zero-funded"

minted0=$(ucall "$NATIVE_REMOTE" 'getTotalMinted()(uint256)' --rpc-url "$L1_RPC")
homecash0=$(ucall "$CASH_TOKEN" 'balanceOf(address)(uint256)' "$ERC20_HOME" --rpc-url "$C_RPC")

# 2) bridge — P's only native ever
bash "$P2_DIR/bridge.sh" "$PAYEE" "$AMT"
bal1=$(cast balance "$PAYEE" --rpc-url "$L1_RPC")
[ "$bal1" = "$AMT" ] || die "payee balance after bridge=$bal1 (expected $AMT)"
say "payee funded only by bridge: 0 -> $bal1"

# 3) payee spends native on gas
rcpt=$(cast send "$SINK" --value "$V" --private-key "$PAYEE_PK" --rpc-url "$L1_RPC" --json)
gas=$(to_dec "$(echo "$rcpt" | jq -r .gasUsed)")
price=$(to_dec "$(echo "$rcpt" | jq -r .effectiveGasPrice)")
fee=$(echo "$gas * $price" | bc)
bal2=$(cast balance "$PAYEE" --rpc-url "$L1_RPC")
debit=$(echo "$bal1 - $bal2" | bc); expect=$(echo "$V + $fee" | bc)
echo
say "payee tx: value=$V  gasUsed=$gas  effGasPrice=$price  fee=$fee"
say "payee debit=$debit   value+fee=$expect"
[ "$debit" = "$expect" ] || die "debit != value+fee — gas not accounted from bridged balance"

# cross-checks
minted1=$(ucall "$NATIVE_REMOTE" 'getTotalMinted()(uint256)' --rpc-url "$L1_RPC")
homecash1=$(ucall "$CASH_TOKEN" 'balanceOf(address)(uint256)' "$ERC20_HOME" --rpc-url "$C_RPC")
collat=$(ucall "$NATIVE_REMOTE" 'getIsCollateralized()(bool)' --rpc-url "$L1_RPC")
echo
say "remote totalMinted: $minted0 -> $minted1   (Δ expect $AMT)"
say "home cash locked:   $homecash0 -> $homecash1   (Δ expect $AMT)"
say "remote collateralized: $collat"
[ "$(echo "$minted1 - $minted0" | bc)" = "$AMT" ] || die "minted Δ mismatch"
[ "$(echo "$homecash1 - $homecash0" | bc)" = "$AMT" ] || die "home cash Δ mismatch"
[ "$collat" = "true" ] || die "remote not collateralized"

echo
say "GATE PASSED ✓ — a fresh L1 account, funded only by bridged C-Chain cash,"
say "                paid its transaction gas from that native balance."
