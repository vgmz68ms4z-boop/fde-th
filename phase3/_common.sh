#!/usr/bin/env bash
# Shared helpers for phase3/* — sourced by each script. Builds on phase2/_common.sh
# (run/env.sh + put_env + cb58_to_hex + say/die/need + ewoq/C-Chain context) and adds the
# P-Chain RPC helper and the locked staking settings (see docs/PHASE3.md "Staking settings").
set -euo pipefail

P3_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$P3_DIR/../phase2/_common.sh"

# P-Chain JSON-RPC: pchain <method> <params-json>
pchain() { need NODE_URI; curl -s -X POST --data "{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"$1\",\"params\":${2:-{}}}" -H 'content-type:application/json' "$NODE_URI/ext/bc/P"; }

# cast call returning a uint, stripping foundry's " [1e..]" scientific annotation.
ucall() { cast call "$@" | awk '{print $1}'; }

# Extract 1-based field <i> from a single-line cast tuple "(a, b, c)" on stdin; also strips
# foundry's " [1.2e3]" annotation from numeric fields. e.g. `cast call ... | tup 6`.
tup() { sed 's/^(//; s/)$//' | awk -F', ' -v i="$1" '{print $i}' | awk '{print $1}'; }

# lowercase (for case-insensitive address compares)
lc() { echo "$1" | tr 'A-F' 'a-f'; }
ZERO_ADDR=0x0000000000000000000000000000000000000000

# NativeTokenStakingManager.initialize(StakingManagerSettings) — values locked in the plan.
STK_MIN_STAKE=5000000000000000000        # 5e18  -> min weight 1 at the factor below
STK_MAX_STAKE=500000000000000000000      # 500e18 -> max weight 100
STK_MIN_DURATION=3600                     # >= VM churnPeriodSeconds (0); asserted at deploy
STK_MIN_DELFEE_BIPS=100
STK_MAX_MULTIPLIER=4
STK_W2V_FACTOR=5000000000000000000       # 5e18  -> 100 native = weight 20 (churn-capped)
REWARD_BIPS=100                           # ExampleRewardCalculator(100); unused until removal
STAKE_VALUE=100000000000000000000        # 100e18 stake for node1
FUND_VALUE=110000000000000000000         # 110e18 bridged to the staker (stake + gas headroom)

# StakingManagerSettings tuple type + StakingManager view tuples (for cast).
STK_SETTINGS_T='(address,uint256,uint256,uint64,uint16,uint8,uint256,address,bytes32)'
VALIDATOR_T='(uint8,bytes,uint64,uint64,uint64,uint64,uint64,uint64)'   # ValidatorManager.getValidator
POS_INFO_T='(address,uint16,uint64,uint64)'                            # StakingManager.getStakingValidator

CONTRACTS="$WORK/contracts"
VM_BASE=icm-contracts/avalanche/validator-manager
