#!/usr/bin/env bash
# Phase 4 shared helpers — cross-chain settlement BOTH ways over the Phase-2 ICTT bridge.
#   forward: payer (C-Chain cash)  --ERC20TokenHome.send-->  payee (L1 native)   [mint]
#   return : payee (L1 native)     --NativeTokenRemote.send--> payer (C-Chain cash) [redeem]
# No new contracts / no re-genesis; reuses the running relayer. Amounts use big-int (python) math
# because 10e18 > int64 and bash arithmetic would overflow.
set -euo pipefail
P4_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$P4_DIR/../phase2/_common.sh"   # run/env.sh + ewoq + C_RPC + cb58_to_hex + put_env + say/die/need
need CASH_TOKEN ERC20_HOME NATIVE_REMOTE BLOCKCHAIN_ID C_BLOCKCHAIN_ID L1_RPC

ZERO=0x0000000000000000000000000000000000000000
L1_BID_HEX=$(cb58_to_hex "$BLOCKCHAIN_ID")    # dest blockchain for forward (C -> L1)
C_BID_HEX=$(cb58_to_hex "$C_BLOCKCHAIN_ID")   # dest blockchain for return  (L1 -> C)

# Amounts — INITIAL > RETURN so the payee keeps enough native to fund the return (+ its gas).
P4_INITIAL="${P4_INITIAL:-10000000000000000000}"   # 10 cash -> 10 native  (payer -> payee)
P4_RETURN="${P4_RETURN:-4000000000000000000}"      #  4 native -> 4 cash   (payee -> payer)
P4_PAYER_GAS="${P4_PAYER_GAS:-1000000000000000000}" # 1 C-Chain AVAX to cover the payer's approve+send gas

# --- big-int arithmetic / formatting (python; values exceed int64) ---
bsub(){ python3 -c "print(int('$1')-int('$2'))"; }
badd(){ python3 -c "print(int('$1')+int('$2'))"; }
bgt(){ python3 -c "exit(0 if int('$1')>int('$2') else 1)"; }
bge(){ python3 -c "exit(0 if int('$1')>=int('$2') else 1)"; }
tok(){ python3 -c "print(f\"{int('$1')/10**18:.6f}\")"; }   # wei -> token, 6dp

# --- balances ---
ccash()   { cast call "$CASH_TOKEN" 'balanceOf(address)(uint256)' "$1" --rpc-url "$C_RPC" | awk '{print $1}'; }  # C-Chain cash
lnative() { cast balance "$1" --rpc-url "$L1_RPC"; }                                                            # L1 native
cnative() { cast balance "$1" --rpc-url "$C_RPC"; }                                                            # C-Chain gas (AVAX)
minted()  { cast call "$NATIVE_REMOTE" 'getTotalMinted()(uint256)' --rpc-url "$L1_RPC" | awk '{print $1}'; }
homelocked(){ ccash "$ERC20_HOME"; }
collat()  { cast call "$NATIVE_REMOTE" 'getIsCollateralized()(bool)' --rpc-url "$L1_RPC"; }

# Poll until `$1` (a command string) outputs `$2` (bridge delivery is async via the relayer).
wait_eq(){ local get="$1" want="$2" label="$3" i cur; for i in $(seq 1 90); do cur=$(eval "$get"); [ "$cur" = "$want" ] && { say "$label ✓"; return 0; }; sleep 2; done; die "$label timed out (got $(eval "$get"), want $want)"; }

# forward: payer's cash -> payee's L1 native (approve + home.send)
pay_forward(){ # <payer_pk> <payee_l1_addr> <amountWei>
  cast send "$CASH_TOKEN" 'approve(address,uint256)' "$ERC20_HOME" "$3" --private-key "$1" --rpc-url "$C_RPC" >/dev/null
  cast send "$ERC20_HOME" 'send((bytes32,address,address,address,uint256,uint256,uint256,address),uint256)' \
    "($L1_BID_HEX,$NATIVE_REMOTE,$2,$ZERO,0,0,200000,$ZERO)" "$3" --private-key "$1" --rpc-url "$C_RPC" >/dev/null
}

# return: payee's L1 native -> payer's C-Chain cash (remote.send, msg.value = amount). The payee
# pays L1 gas from its bridged native here too — which is itself the "spendable native" proof.
pay_return(){ # <payee_pk> <payer_c_addr> <amountWei>
  cast send "$NATIVE_REMOTE" 'send((bytes32,address,address,address,uint256,uint256,uint256,address))' \
    "($C_BID_HEX,$ERC20_HOME,$2,$ZERO,0,0,200000,$ZERO)" --value "$3" --private-key "$1" --rpc-url "$L1_RPC" >/dev/null
}

# Provision an account key: reuse $1's value if the named var is set, else generate a fresh key.
# Prints "PK EVM". Fresh-by-default keeps the demo repeatable with no persisted state.
new_account(){ # <existing_pk_or_empty>
  if [ -n "${1:-}" ]; then echo "$1 $(cast wallet address "$1")";
  else local kp; kp=$(cast wallet new --json); echo "$(echo "$kp"|jq -r '.[0].private_key') $(echo "$kp"|jq -r '.[0].address')"; fi
}
