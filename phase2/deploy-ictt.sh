#!/usr/bin/env bash
# Phase 2 — Step B. Deploy the ICTT token-transfer pieces + the cash ERC-20.
#   C-Chain (ewoq):    ExampleERC20 (18-dec "tokenized cash", 1e28 supply) + ERC20TokenHome.
#   L1 (deployer):     NativeTokenRemote wired to the C-Chain home; grant it Native-Minter rights.
# Writes CASH_TOKEN, ERC20_HOME, NATIVE_REMOTE, INITIAL_RESERVE_IMBALANCE to run/env.sh.
source "$(dirname "$0")/_common.sh"
need REGISTRY_C REGISTRY_L1 C_BLOCKCHAIN_ID DEPLOYER_PK DEPLOYER_EVM L1_RPC

# initialReserveImbalance = pre-bridge native to back. Genesis minted 1e26 to the deployer and
# Phase 1 minted none; base-fee burning only *reduces* circulating native, so 1e26 is an exact
# upper bound -> the home stays fully (>=) collateralised. Immutable once constructed.
IMBALANCE=100000000000000000000000000   # 1e26 wei

CBID_HEX=$(cb58_to_hex "$C_BLOCKCHAIN_ID")
[ "${#CBID_HEX}" = 66 ] || die "C blockchain id hex wrong length: $CBID_HEX"

create() { # create <rpc> <pk> <bytecode> <abi-encoded-args-or-empty> -> contractAddress
  local rpc=$1 pk=$2 code=$3 args=${4:-}
  local res; res=$(cast send --private-key "$pk" --rpc-url "$rpc" --json --create "0x${code#0x}${args#0x}")
  [ "$(echo "$res" | jq -r .status)" = "0x1" ] || die "deploy failed (status $(echo "$res" | jq -r .status))"
  echo "$res" | jq -r .contractAddress
}

# --- C-Chain: cash ERC-20 (held by ewoq) ---
say "[C-Chain] ExampleERC20 (cash)"
CASH_TOKEN=$(create "$C_RPC" "$EWOQ_PK" "$(bytecode_of ExampleERC20)")
SUPPLY=$(ucall "$CASH_TOKEN" 'totalSupply()(uint256)' --rpc-url "$C_RPC")
DEC=$(ucall "$CASH_TOKEN" 'decimals()(uint8)' --rpc-url "$C_RPC")
say "  @ $CASH_TOKEN  supply=$SUPPLY decimals=$DEC"
[ "$DEC" = 18 ] || die "cash decimals=$DEC (expected 18)"
lt "$SUPPLY" "$IMBALANCE" && die "cash supply $SUPPLY < required collateral $IMBALANCE"

# --- C-Chain: ERC20TokenHome(registry, manager=ewoq, minVer=1, token, 18) ---
say "[C-Chain] ERC20TokenHome"
HOME_ARGS=$(cast abi-encode "constructor(address,address,uint256,address,uint8)" "$REGISTRY_C" "$EWOQ_ADDR" 1 "$CASH_TOKEN" 18)
ERC20_HOME=$(create "$C_RPC" "$EWOQ_PK" "$(bytecode_of ERC20TokenHome)" "$HOME_ARGS")
say "  @ $ERC20_HOME"

# --- L1: NativeTokenRemote(settings, "CASH", imbalance, rewardPct=0) ---
say "[L1] NativeTokenRemote (imbalance=$IMBALANCE)"
REMOTE_ARGS=$(cast abi-encode \
  "constructor((address,address,uint256,bytes32,address,uint8),string,uint256,uint256)" \
  "($REGISTRY_L1,$DEPLOYER_EVM,1,$CBID_HEX,$ERC20_HOME,18)" "CASH" "$IMBALANCE" 0)
NATIVE_REMOTE=$(create "$L1_RPC" "$DEPLOYER_PK" "$(bytecode_of NativeTokenRemote)" "$REMOTE_ARGS")
[ "$(cast codesize "$NATIVE_REMOTE" --rpc-url "$L1_RPC")" != "0" ] || die "remote has no code"
say "  @ $NATIVE_REMOTE"

# --- L1: grant the remote Native-Minter rights (deployer is the minter admin) ---
say "[L1] Native Minter setEnabled(remote)"
cast send "$NATIVE_MINTER" 'setEnabled(address)' "$NATIVE_REMOTE" --private-key "$DEPLOYER_PK" --rpc-url "$L1_RPC" >/dev/null
ROLE=$(ucall "$NATIVE_MINTER" 'readAllowList(address)(uint256)' "$NATIVE_REMOTE" --rpc-url "$L1_RPC")
[ "$ROLE" = "1" ] || [ "$ROLE" = "2" ] || die "remote minter role=$ROLE (expected enabled 1/2)"
say "  remote enabled as minter (role=$ROLE)"

put_env CASH_TOKEN "$CASH_TOKEN"
put_env ERC20_HOME "$ERC20_HOME"
put_env NATIVE_REMOTE "$NATIVE_REMOTE"
put_env INITIAL_RESERVE_IMBALANCE "$IMBALANCE"
say "done. cash=$CASH_TOKEN home=$ERC20_HOME remote=$NATIVE_REMOTE"
