#!/usr/bin/env bash
# Phase 4 — reusable ONE-WAY settlement between explicit accounts (either direction).
#   forward: settle.sh forward <payer_pk> <payee_l1_addr> <amountWei>   (C-Chain cash -> L1 native)
#   return : settle.sh return  <payee_pk> <payer_c_addr>  <amountWei>   (L1 native -> C-Chain cash)
# Prints the recipient's relevant balance before/after. The SENDER must already be funded
# (cash+C-Chain gas for forward; L1 native for return). For the full repeatable demo+gate that
# provisions accounts and settles BOTH ways, use verify.sh.
source "$(dirname "$0")/_common.sh"
DIR="${1:?usage: settle.sh forward|return <from_pk> <recipient_addr> <amountWei>}"
FROM_PK="${2:?<from private key>}"; TO="${3:?<recipient address>}"; AMT="${4:?<amountWei>}"

case "$DIR" in
  forward)
    b=$(lnative "$TO"); say "forward $(tok "$AMT") cash->native to payee $TO (L1 native before: $(tok "$b"))"
    pay_forward "$FROM_PK" "$TO" "$AMT"
    wait_eq "lnative $TO" "$(badd "$b" "$AMT")" "payee L1 native +$(tok "$AMT")"
    say "done — payee L1 native now $(tok "$(lnative "$TO")")" ;;
  return)
    b=$(ccash "$TO"); say "return $(tok "$AMT") native->cash to payer $TO (C-Chain cash before: $(tok "$b"))"
    pay_return "$FROM_PK" "$TO" "$AMT"
    wait_eq "ccash $TO" "$(badd "$b" "$AMT")" "payer C-Chain cash +$(tok "$AMT")"
    say "done — payer C-Chain cash now $(tok "$(ccash "$TO")")" ;;
  *) die "unknown direction '$DIR' (want forward|return)" ;;
esac
