#!/usr/bin/env bash
# Phase 3 — Step B. Hand validator-set control PoA -> PoS (IRREVERSIBLE).
#   PoAManager.transferValidatorManagerOwnership(STAKING_MANAGER) sets ValidatorManager.owner =
#   STAKING_MANAGER. After this, PoAManager can no longer drive the set; only the StakingManager can.
#   There is NO contract path back (only PoAManager.sol:92 ever calls VM.transferOwnership, and it
#   loses ownership in the act) — gated pre/post.
source "$(dirname "$0")/_common.sh"
need DEPLOYER_PK DEPLOYER_EVM L1_RPC VM_ADDR POA_ADDR STAKING_MANAGER

# --- pre-gate: target must be a deployed, initialized StakingManager (one-way op) ---
[ "$(cast code "$STAKING_MANAGER" --rpc-url "$L1_RPC")" != "0x" ] || die "STAKING_MANAGER has no code — refusing irreversible handoff"
mgr=$(cast call "$STAKING_MANAGER" "getStakingManagerSettings()($STK_SETTINGS_T)" --rpc-url "$L1_RPC" 2>/dev/null | tup 1 || echo "")
[ "$(lc "${mgr:-0x0}")" = "$(lc "$VM_ADDR")" ] || die "STAKING_MANAGER not initialized for this VM (settings.manager=$mgr) — run deploy-staking.sh"

owner_before=$(cast call "$VM_ADDR" 'owner()(address)' --rpc-url "$L1_RPC")
if [ "$(lc "$owner_before")" = "$(lc "$STAKING_MANAGER")" ]; then
  say "VM owner already == STAKING_MANAGER — handoff already done"; exit 0
fi
[ "$(lc "$owner_before")" = "$(lc "$POA_ADDR")" ] || die "VM owner is $owner_before, expected PoAManager $POA_ADDR"
say "VM owner before = $owner_before (PoAManager). Transferring to StakingManager $STAKING_MANAGER ..."

# --- the handoff (admin = PoAManager owner = deployer) ---
cast send "$POA_ADDR" 'transferValidatorManagerOwnership(address)' "$STAKING_MANAGER" \
  --private-key "$DEPLOYER_PK" --rpc-url "$L1_RPC" >/dev/null

# --- post-gate: VM owner moved, and PoAManager can no longer drive the VM ---
owner_after=$(cast call "$VM_ADDR" 'owner()(address)' --rpc-url "$L1_RPC")
[ "$(lc "$owner_after")" = "$(lc "$STAKING_MANAGER")" ] || die "handoff failed: VM owner = $owner_after"
say "VM owner after  = $owner_after (StakingManager) ✓"

# Re-calling transferValidatorManagerOwnership now reverts (PoAManager no longer owns the VM, so its
# inner _manager.transferOwnership reverts). eth_call from the admin must fail -> handoff proven.
if cast call --from "$DEPLOYER_EVM" "$POA_ADDR" 'transferValidatorManagerOwnership(address)' "$DEPLOYER_EVM" --rpc-url "$L1_RPC" >/dev/null 2>&1; then
  die "handoff NOT proven: PoAManager can still drive the VM"
fi
say "handoff proven ✓ (PoAManager path reverts — only the StakingManager controls the set)"
