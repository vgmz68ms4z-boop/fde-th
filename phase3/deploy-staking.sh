#!/usr/bin/env bash
# Phase 3 — Step A. Deploy the PoS contracts on the L1 and initialize the StakingManager.
#   ExampleRewardCalculator(REWARD_BIPS) then NativeTokenStakingManager(ICMInitializable.Allowed)
#   -> initialize(StakingManagerSettings). NativeTokenStakingManager links ValidatorMessages, so
#   it is deployed against the existing LIB_ADDR (Phase-1). Persists STAKING_MANAGER, REWARD_CALC.
source "$(dirname "$0")/_common.sh"
need DEPLOYER_PK DEPLOYER_EVM L1_RPC VM_ADDR LIB_ADDR BLOCKCHAIN_ID
export FOUNDRY_DISABLE_NIGHTLY_WARNING=1
cd "$CONTRACTS"

# Artifacts must be compiled (foundry out/).
for a in NativeTokenStakingManager ExampleRewardCalculator; do
  [ -f "out/$a.sol/$a.json" ] || die "missing artifact out/$a.sol/$a.json (build contracts first)"
done

# Settings dependency: minimumStakeDuration is validated < manager.getChurnPeriodSeconds().
churn=$(ucall "$VM_ADDR" 'getChurnPeriodSeconds()(uint64)' --rpc-url "$L1_RPC")
[ "$churn" -le "$STK_MIN_DURATION" ] || die "churnPeriodSeconds=$churn > minStakeDuration=$STK_MIN_DURATION — init would revert (StakingManager.sol:174)"
say "churnPeriodSeconds=$churn <= $STK_MIN_DURATION ✓"

dep() { forge create "$1" --private-key "$DEPLOYER_PK" --rpc-url "$L1_RPC" --broadcast "${@:2}" 2>/dev/null | awk '/Deployed to:/{print $NF}'; }
coded() { [ "$(cast code "$1" --rpc-url "$L1_RPC")" != "0x" ] || die "no code at $1"; }

# Reuse if already deployed (idempotent re-run).
if [ -z "${REWARD_CALC:-}" ]; then
  REWARD_CALC=$(dep "$VM_BASE/ExampleRewardCalculator.sol:ExampleRewardCalculator" --constructor-args "$REWARD_BIPS")
  coded "$REWARD_CALC"; put_env REWARD_CALC "$REWARD_CALC"; say "ExampleRewardCalculator($REWARD_BIPS) = $REWARD_CALC"
else
  say "REWARD_CALC already set ($REWARD_CALC) — reusing"
fi

if [ -z "${STAKING_MANAGER:-}" ]; then
  STAKING_MANAGER=$(dep "$VM_BASE/NativeTokenStakingManager.sol:NativeTokenStakingManager" \
    --libraries "$VM_BASE/ValidatorMessages.sol:ValidatorMessages:$LIB_ADDR" \
    --constructor-args 0)   # ICMInitializable.Allowed = 0 (enum first member)
  coded "$STAKING_MANAGER"; put_env STAKING_MANAGER "$STAKING_MANAGER"; say "NativeTokenStakingManager = $STAKING_MANAGER"
else
  say "STAKING_MANAGER already set ($STAKING_MANAGER) — reusing"
fi

# initialize(StakingManagerSettings) — skip if already initialized (settings.manager set).
UPTIME_BID=$(cb58_to_hex "$BLOCKCHAIN_ID")
cur_mgr=$(cast call "$STAKING_MANAGER" "getStakingManagerSettings()($STK_SETTINGS_T)" --rpc-url "$L1_RPC" 2>/dev/null | tup 1 || echo "")
if [ "$(lc "${cur_mgr:-0x0}")" = "$(lc "$VM_ADDR")" ]; then
  say "StakingManager already initialized (manager=$VM_ADDR) — skipping initialize"
else
  say "initialize(StakingManagerSettings) manager=$VM_ADDR factor=$STK_W2V_FACTOR uptimeBID=$UPTIME_BID"
  cast send "$STAKING_MANAGER" "initialize($STK_SETTINGS_T)" \
    "($VM_ADDR,$STK_MIN_STAKE,$STK_MAX_STAKE,$STK_MIN_DURATION,$STK_MIN_DELFEE_BIPS,$STK_MAX_MULTIPLIER,$STK_W2V_FACTOR,$REWARD_CALC,$UPTIME_BID)" \
    --private-key "$DEPLOYER_PK" --rpc-url "$L1_RPC" >/dev/null
  mgr=$(cast call "$STAKING_MANAGER" "getStakingManagerSettings()($STK_SETTINGS_T)" --rpc-url "$L1_RPC" | tup 1)
  [ "$(lc "$mgr")" = "$(lc "$VM_ADDR")" ] || die "post-init settings.manager=$mgr != VM_ADDR"
  say "initialized ✓ (settings.manager == VM_ADDR)"
fi

say "Step A done. STAKING_MANAGER=$STAKING_MANAGER REWARD_CALC=$REWARD_CALC"
