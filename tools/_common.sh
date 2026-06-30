#!/usr/bin/env bash
# Shared helpers for tools/* — sourced by each script.
# Loads run/env.sh for connection defaults (L1_RPC, NODE_URI, SUBNET_ID, VM_ADDR, ...).
# Any of those may be overridden by exporting the env var before invoking a tool.
set -euo pipefail

TOOLS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WORK_DIR="$(cd "$TOOLS_DIR/.." && pwd)"
[ -f "$WORK_DIR/run/env.sh" ] && source "$WORK_DIR/run/env.sh"

# Native Minter precompile (subnet-evm), fixed address.
NATIVE_MINTER=0x0200000000000000000000000000000000000001

die()  { echo "error: $*" >&2; exit 1; }
need() { for v in "$@"; do [ -n "${!v:-}" ] || die "missing \$$v (set it in run/env.sh or export it)"; done; }
rpc()  { need L1_RPC; echo "$L1_RPC"; }

# Decode a CB58 Avalanche ID (subnet/chain/validation) or NodeID to 0x-prefixed hex.
cb58_to_hex() {
  local s="$1"; s="${s#NodeID-}"
  python3 - "$s" <<'PY'
import sys
A="123456789ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz"
s=sys.argv[1]; n=0
for c in s: n=n*58+A.index(c)
b=n.to_bytes((n.bit_length()+7)//8,'big'); b=b'\x00'*(len(s)-len(s.lstrip('1')))+b
print('0x'+b[:-4].hex())   # drop 4-byte checksum
PY
}

dec2hex() { printf '0x%x' "$1"; }

# P-chain JSON-RPC: pchain <method> <params-json>
pchain() { need NODE_URI; curl -s -X POST --data "{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"$1\",\"params\":${2:-{}}}" -H 'content-type:application/json' "$NODE_URI/ext/bc/P"; }
# L1 EVM JSON-RPC: ljson <method> <params-json>
ljson()  { curl -s -X POST --data "{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"$1\",\"params\":${2:-[]}}" -H 'content-type:application/json' "$(rpc)"; }

# Default signer for state-changing tools.
signer_key() { echo "${KEY:-${DEPLOYER_PK:-}}"; }
