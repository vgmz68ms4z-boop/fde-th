# Phase 3 — convert PoA → PoS and add a staked validator (plan)

> Working doc for Phase 3 (mirrors `docs/PHASE2.md`). **Status: PLANNED — not yet built.** Verified
> against pinned source in `/opt/fde/repos` (citations inline). Build is a separate go-ahead.

## Context / goal
Running L1 (chainId 99001): `ValidatorManager` owned by `PoAManager` (admin EOA); one validator
(node0, weight 100, registered by the Phase-1 conversion — **non-staked**); a working ICTT bridge so
the C-Chain cash ERC-20 is the L1 native token (Phase 2). Phase 3 hands validator-set control to a
**`NativeTokenStakingManager`** (stake = the bridged native token) and adds **node1** as a **second
validator through the staking flow** (deposit stake → P-Chain round trip), not the conversion tx.

**Done-when:** node1 is **Active in BOTH P-Chain state and the L1 `ValidatorManager`**, reached via
the StakingManager staking flow; plus we **prove the handoff** (admin/PoAManager can no longer control
the set — the StakingManager does).

## Decisions (locked)
1. **node1 is the 2nd validator and genuinely validates** (tracks the subnet). Requires one
   `tmpnetctl restart-network` (only restart granularity available) → dynamic ports change → refresh
   `run/env.sh` + restart relayer + sig-aggregator. Chain/contract/bridge state persists across the
   restart. node1's BLS pubkey + PoP are already available
   (`a717…bbca9` / `8728…df0b` via `info.getNodeID`).
2. **Stake = bridged native.** A dedicated staker key is funded by **bridging cash** via
   `phase2/bridge.sh` (demonstrates the token's staking role). Stake **100 native**.
3. **Weight asymmetry accepted (Option A).** Churn (`churnPeriodSeconds=0`, `maxChurn=20%`, resets per
   call → cap = 20% of current total — `ValidatorManager.sol:718-763`) limits a single registration to
   weight ≤ 20 vs node0's 100. `weightToValueFactor=5e18` makes **100 native → weight 20**, so node1's
   *economic stake* matches node0's "100" while voting weight is the churn-capped 20. The asymmetry is
   the churn rail working as designed — explained in the writeup, not hidden.
4. **Reuse everything:** the Phase-1 `initl1` Go tool (warp message build + aggregator client + warp
   **predicate** delivery + `waitMined`) is the basis for the `completeValidatorRegistration` leg;
   `phase2/bridge.sh` funds the staker; `phase2/start-relayer.sh` restarts the relayer; `platform-cli
   l1 register-validator` does the P-Chain tx; `tools/_common.sh` `cb58_to_hex` + PChainOwner encoding.

## Key contract facts (verified)
- `NativeTokenStakingManager`: deploy directly (`ICMInitializable.Allowed`, no proxy) then
  `initialize(StakingManagerSettings)` (`IStakingManager.sol:35-45`). `initiateValidatorRegistration`
  is **payable** — `msg.value` is the stake (`NativeTokenStakingManager.sol:61-80`); weight =
  `value / weightToValueFactor` (`StakingManager.sol:530`). `completeValidatorRegistration(msgIndex)`
  passes through to the ValidatorManager (`StakingManager.sol:520`).
- Handoff: `PoAManager.transferValidatorManagerOwnership(stakingManager)` →
  `ValidatorManager.owner = stakingManager` (`PoAManager.sol:89-93`). The StakingManager then drives
  the set as `onlyOwner`; ValidatorManager needs no back-reference.
- Coexistence: node0 (non-PoS) is tolerated — `_isPoSValidator` is false for it (owner==0), no stake
  bookkeeping required (`StakingManager.sol:1012-1017`).
- A PoS validator's **own weight is fixed at registration**; only delegation changes it afterward
  (`StakingManager.sol:665`). node0's weight can only be changed pre-handoff via the PoAManager. (Why
  true weight parity is out of scope — see end.)
- `rewardCalculator` must be non-zero at init but is only used at removal; `ExampleRewardCalculator
  (rewardBasisPoints)` suffices (`StakingManager.sol:169-171`, `ExampleRewardCalculator.sol:19`).

## Staking settings (NativeTokenStakingManager.initialize)
`manager=VM_ADDR`, `minimumStakeAmount=5e18`, `maximumStakeAmount=500e18`,
`minimumStakeDuration=3600`, `minimumDelegationFeeBips=100`, `maximumStakeMultiplier=4`,
`weightToValueFactor=5e18`, `rewardCalculator=ExampleRewardCalculator(100)`,
`uptimeBlockchainID=<L1 blockchainID hex>`. (Reward/uptime unused until removal — not exercised in P3.)

## Build steps
- **0. Track node1 + refresh** → `phase3/track-node1.sh`: add `"track-subnets":"<SUBNET_ID>"` to node1's
  `config.json .flags`; `tmpnetctl restart-network`; **refresh** `run/env.sh` (re-derive NODE_URI/
  L1_RPC/C_RPC + both nodes' staking addrs from `process.json` — ports change, G4); regenerate
  `run/sigagg-config.json` with **both** primary peers + the L1 subnet; restart relayer
  (`phase2/start-relayer.sh`) and sig-aggregator (tmux). Wait until node1 has bootstrapped the L1
  chain. Verify: L1 still producing, relayer quorum on both subnets, node0 still validating.
- **A. Deploy PoS contracts** → `phase3/deploy-staking.sh` (L1, deployer): verify artifacts +
  `linkReferences` (link `ValidatorMessages` at the existing `LIB_ADDR` if needed — Phase 1 G7b);
  deploy `ExampleRewardCalculator(100)`; deploy `NativeTokenStakingManager(ICMInitializable.Allowed)`
  then `initialize(settings)`. Persist `STAKING_MANAGER`, `REWARD_CALC`.
- **B. Handoff PoA→PoS** → `phase3/handoff.sh`:
  `PoAManager.transferValidatorManagerOwnership(stakingManager)`. **Verify handoff:**
  `ValidatorManager.owner == stakingManager`; the admin→PoAManager initiate path now reverts; only the
  StakingManager can drive the set.
- **C. Fund staker** → reuse `phase2/bridge.sh`: new staker key; bridge ~110 cash → native to it
  (100 stake + gas headroom). Persist `STAKER_PK/EVM`.
- **D. Register node1 via staking (the round trip)** → `phase3/register-validator.sh` +
  `phase3/registerl1/` (Go, from `initl1`):
  1. `StakingManager.initiateValidatorRegistration{value:100e18}(node1 nodeID, blsPub,
     remainingBalanceOwner=(1,[staker]), disableOwner=(1,[staker]), delegationFeeBips=100,
     minStakeDuration=3600, rewardRecipient=staker)` → emits RegisterL1Validator warp msg; returns
     validationID.
  2. Go tool: retrieve the unsigned RegisterL1ValidatorMessage (SendWarpMessage event / warp_getMessage)
     → aggregate with the **L1 subnet** (sig-aggregator) → signed message.
  3. `platform-cli l1 register-validator --message <signed> --pop <node1 PoP> --balance 1 --key-name
     ewoq` → `RegisterL1ValidatorTx` on P-Chain (ewoq pays the validator balance).
  4. Go tool: construct the P-Chain ack `L1ValidatorRegistrationMessage(validationID, registered=true)`
     → aggregate with the **primary network** (both nodes) → deliver `StakingManager.completeValidator
     Registration(msgIndex)` via the **warp predicate** tx (reuse initl1 delivery).
  - Time-bounded; must finish within the 1-day `registrationExpiry`.
- **E. Verify** → `phase3/verify.sh`:
  - P-Chain `getCurrentValidators(SUBNET_ID)` → **2** validators incl. node1.
  - `ValidatorManager.getValidator(validationID)` → Active, weight 20; node0 still Active (100);
    `l1TotalWeight == 120`.
  - **Via staking, not conversion:** StakingManager PoS-info for node1 has `owner==staker` (≠0);
    node0's is 0 (PoA-origin) — proves node1 came through the staking flow.
  - **Handoff proven:** `ValidatorManager.owner == StakingManager`; admin/PoAManager path reverts.
  - node1 genuinely validating: in the current validator set and the L1 keeps producing blocks.

## Files
- **New:** `phase3/{track-node1,deploy-staking,handoff,register-validator,verify}.sh`,
  `phase3/registerl1/` (Go tool, reuses `phase1/initl1` warp/aggregator/predicate code),
  `phase3/_common.sh` (sources `phase2/_common.sh`).
- **Modify:** `run/env.sh` (STAKING_MANAGER/REWARD_CALC/STAKER_*/VALIDATION_ID_NODE1; refreshed ports),
  `run/sigagg-config.json` (both peers, refreshed ports), `docs/*`, `WRITEUP.md`.
- **Reuse:** `phase1/initl1`, `phase2/bridge.sh`, `phase2/start-relayer.sh`, `phase2/_common.sh`,
  `tools/{_common,validator-admin}.sh`, `platform-cli l1`, compiled
  `NativeTokenStakingManager` / `ExampleRewardCalculator` artifacts.

## Cross-phase fit
- **Phase 2 reuse:** stake is bridged native (the token's 3rd role) via the existing bridge; relayer
  refreshed, not rebuilt.
- **Phase 4 (settlement):** unaffected — still a C-Chain→L1 cash→native payment via the same bridge;
  the larger/refreshed validator set only strengthens warp signing.
- **Restart impact contained:** the refresh routine (step 0) is the single disruptive action; all
  later steps run on stable refreshed ports.

## Risks (verify during build; log to GOTCHAS)
- **restart-network port churn** — biggest operational risk; mitigated by the env/sigagg/relayer
  refresh + reconnection checks. Confirm the relayer regains quorum on both subnets after restart.
- **Warp round trip** (unsigned-message retrieval, ack reconstruction, predicate delivery) — main
  engineering risk; mitigated by reusing proven `initl1` patterns; test each leg, time-bounded.
- **Churn boundary** — weight exactly 20 is allowed (strict `<`); if flaky, stake for weight 19.
- **L1→P signing at initiate** is by node0 alone (sole validator then); ensure node0 reachable by the
  sig-aggregator. **P→L1 ack** needs 67% of primary = **both** nodes; ensure both tracked.
- **StakingManager library linking** — verify `linkReferences`; reuse `LIB_ADDR` if it links ValidatorMessages.

## Future improvements (out of project scope)
- **Weight parity via delegation** (the rejected Option B): register node1 at 20, then add ~80 weight
  through `initiateDelegatorRegistration` over ~3–4 churn-limited delegation round trips → node1 ≈
  node0. Demonstrates the delegation lifecycle; node1's weight would be mostly delegated (why it's not
  the headline path). Also enables true rebalancing (repeated weight-update round trips) since a PoS
  validator's *own* weight is fixed at registration and only delegation moves it afterward.
- **Stake teardown / rewards:** validator removal + stake withdrawal + reward accrual (exercises the
  reward calculator + uptime proofs) — the reverse round trip, deferred.
