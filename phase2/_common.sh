#!/usr/bin/env bash
# Shared helpers for phase2/* — sourced by each script. Loads run/env.sh and adds
# C-Chain + ewoq context and an idempotent env-upsert. No external network calls.
set -euo pipefail

P2_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WORK="$(cd "$P2_DIR/.." && pwd)"
ENV_FILE="$WORK/run/env.sh"
[ -f "$ENV_FILE" ] && source "$ENV_FILE"

# Primary-network C-Chain RPC and the well-known tmpnet funder key (ewoq / HardHat key).
# ewoq EVM addr 0x8db97C7cEcE249c2b98bDC0226Cc4C2A57BF52FC is pre-funded on the tmpnet C-Chain.
C_RPC="${C_RPC:-$NODE_URI/ext/bc/C/rpc}"
EWOQ_PK="${EWOQ_PK:-0x56289e99c94b6912bfc12adc093c9b51124f0dc54ac7a766b2bc5ccf558d8027}"
EWOQ_ADDR="${EWOQ_ADDR:-0x8db97C7cEcE249c2b98bDC0226Cc4C2A57BF52FC}"
NATIVE_MINTER="${NATIVE_MINTER:-0x0200000000000000000000000000000000000001}"

# Local pinned ICTT/Teleporter artifacts (compiled offline) + Nick's-method fixtures.
OUT="$WORK/contracts/out"
TP_FIXTURES=/opt/fde/repos/icm-services/tests/utils

die() { echo "error: $*" >&2; exit 1; }
say() { echo ">> $*"; }
need() { for v in "$@"; do [ -n "${!v:-}" ] || die "missing \$$v (run earlier phase2 steps first)"; done; }

# Decode a CB58 Avalanche ID to 0x-prefixed 32-byte hex (drops the 4-byte checksum).
cb58_to_hex() {
  python3 - "${1#NodeID-}" <<'PY'
import sys
A="123456789ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz"
s=sys.argv[1]; n=0
for c in s: n=n*58+A.index(c)
b=n.to_bytes((n.bit_length()+7)//8,'big'); b=b'\x00'*(len(s)-len(s.lstrip('1')))+b
print('0x'+b[:-4].hex())
PY
}

# Read a forge artifact's creation bytecode (0x-prefixed).
bytecode_of() { jq -r '.bytecode.object' "$OUT/$1.sol/$1.json"; }

# Idempotently upsert `export KEY=VALUE` into run/env.sh and the current shell.
put_env() {
  local k="$1" v="$2"
  touch "$ENV_FILE"
  grep -v "^export ${k}=" "$ENV_FILE" > "$ENV_FILE.tmp" 2>/dev/null || true
  mv "$ENV_FILE.tmp" "$ENV_FILE"
  echo "export ${k}=${v}" >> "$ENV_FILE"
  export "${k}=${v}"
}

# Big-int compare via bc: returns 0 (true) if $1 < $2.
lt() { [ "$(echo "$1 < $2" | bc)" = "1" ]; }

# cast call returning a uint, stripping foundry's " [1e..]" scientific annotation.
ucall() { cast call "$@" | awk '{print $1}'; }
