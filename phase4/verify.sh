#!/usr/bin/env bash
# Phase 4 — cross-chain settlement demo + GATE, BOTH directions, REPEATABLE.
#   forward: payer (C-Chain) pays payee (L1)  — cash leaves C-Chain, arrives as spendable L1 native
#   return : payee (L1) pays payer (C-Chain)  — a smaller native->cash payment back
# Repeatable: provisions FRESH payer/payee each run (no persisted state), funds from the ewoq
# treasury, runs the round trip, and prints wallet addresses + balances on BOTH chains before/after.
# Override amounts/keys via env: P4_INITIAL, P4_RETURN, PAYER_PK, PAYEE_PK.
source "$(dirname "$0")/_common.sh"

bgt "$P4_INITIAL" "$P4_RETURN" || die "P4_INITIAL ($P4_INITIAL) must be > P4_RETURN ($P4_RETURN) to fund the return"
fail=0; ok(){ echo "  PASS  $1"; }; no(){ echo "  FAIL  $1"; fail=1; }

# --- provision fresh payer (C-Chain) + payee (L1) ---
read -r PAYER_PK PAYER <<<"$(new_account "${PAYER_PK:-}")"
read -r PAYEE_PK PAYEE <<<"$(new_account "${PAYEE_PK:-}")"
say "funding payer with $(tok "$P4_INITIAL") cash + gas from ewoq (payee starts empty — funded only by the bridge)"
cast send "$CASH_TOKEN" 'transfer(address,uint256)' "$PAYER" "$P4_INITIAL" --private-key "$EWOQ_PK" --rpc-url "$C_RPC" >/dev/null
cast send --value "$P4_PAYER_GAS" "$PAYER" --private-key "$EWOQ_PK" --rpc-url "$C_RPC" >/dev/null

cat <<EOF

WALLETS
  payer (C-Chain)  $PAYER
  payee (L1)       $PAYEE
  amounts: forward $(tok "$P4_INITIAL") cash->native   |   return $(tok "$P4_RETURN") native->cash
EOF

snap(){ # prints a two-chain balance table with label $1
  printf '\n%s\n' "$1"
  printf '  payer  C-Chain cash = %-14s   L1 native = %s\n' "$(tok "$(ccash "$PAYER")")" "$(tok "$(lnative "$PAYER")")"
  printf '  payee  C-Chain cash = %-14s   L1 native = %s\n' "$(tok "$(ccash "$PAYEE")")" "$(tok "$(lnative "$PAYEE")")"
  printf '  bridge home cash-locked = %-14s  remote totalMinted = %-14s  collateralized = %s\n' \
    "$(tok "$(homelocked)")" "$(tok "$(minted)")" "$(collat)"
}

# --- BEFORE ---
payer_cash0=$(ccash "$PAYER"); payee_native0=$(lnative "$PAYEE"); locked0=$(homelocked); minted0=$(minted)
snap "BEFORE"

# --- LEG 1: forward (payer C-Chain cash -> payee L1 native) ---
say "leg 1 (forward): payer pays payee $(tok "$P4_INITIAL")  [C-Chain cash -> L1 native]"
pay_forward "$PAYER_PK" "$PAYEE" "$P4_INITIAL"
wait_eq "lnative $PAYEE" "$P4_INITIAL" "payee received $(tok "$P4_INITIAL") native on L1"
snap "AFTER FORWARD"

# --- LEG 2: return (payee L1 native -> payer C-Chain cash), smaller ---
say "leg 2 (return): payee pays payer $(tok "$P4_RETURN")  [L1 native -> C-Chain cash] (payee also pays its own L1 gas from bridged native)"
pay_return "$PAYEE_PK" "$PAYER" "$P4_RETURN"
wait_eq "ccash $PAYER" "$P4_RETURN" "payer received $(tok "$P4_RETURN") cash back on the C-Chain"
snap "AFTER RETURN"

# --- GATE (balances on BOTH chains prove the payments, end to end) ---
payer_cash1=$(ccash "$PAYER"); payee_native1=$(lnative "$PAYEE"); locked1=$(homelocked); minted1=$(minted)
net_payer=$(bsub "$payer_cash1" "$payer_cash0")        # expect -(INITIAL-RETURN)
want_net=$(bsub "$P4_RETURN" "$P4_INITIAL")
net_settled=$(bsub "$P4_INITIAL" "$P4_RETURN")         # net value that ended up on the L1 side
dlock=$(bsub "$locked1" "$locked0"); dmint=$(bsub "$minted1" "$minted0")

echo
echo "== GATE =="
[ "$payee_native0" = "0" ] && ok "payee started with 0 native (funded only by the bridge)" || no "payee did not start at 0 (=$payee_native0)"
[ "$net_payer" = "$want_net" ] && ok "payer C-Chain cash net = $(tok "$net_payer") (= return - initial)" || no "payer cash net $(tok "$net_payer") != $(tok "$want_net")"
{ bgt "$payee_native1" 0 && ! bgt "$payee_native1" "$net_settled"; } && ok "payee L1 native = $(tok "$payee_native1") (>0, ≈ initial-return minus gas)" || no "payee native $(tok "$payee_native1") out of range"
# home cash-locked is NET (lock INITIAL forward, release RETURN back) = INITIAL-RETURN; it backs the
# net native the payee still holds. getTotalMinted is GROSS (forward mint only — burns aren't subtracted).
[ "$dlock" = "$net_settled" ] && ok "collateral: home cash-locked Δ = $(tok "$net_settled") (net settled — backs the payee's remaining native)" || no "home locked Δ $(tok "$dlock") != net $(tok "$net_settled")"
[ "$dmint" = "$P4_INITIAL" ] && ok "mint: remote getTotalMinted Δ = $(tok "$P4_INITIAL") (gross forward mint; the return burn isn't subtracted)" || no "minted Δ $(tok "$dmint") != gross $(tok "$P4_INITIAL")"
[ "$(collat)" = "true" ] && ok "remote still fully collateralized" || no "remote not collateralized"

echo
[ "$fail" = "0" ] && say "PHASE 4 SETTLEMENT VERIFIED ✓ (both directions; re-run any time)" || die "phase 4 verification FAILED"
