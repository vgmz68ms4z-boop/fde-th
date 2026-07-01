# Phase 3 — convert PoA → PoS and add a staked validator (plan)

> **Status: ✅ COMPLETE & VERIFIED** (executed on the live L1 2026-07-01). `phase3/verify.sh` passes
> all checks. See **Results** below; the plan/design detail follows.

## Results (as built)
Reproduce: `phase3/track-node1.sh` → `phase3/deploy-staking.sh` → `phase3/handoff.sh` →
`phase3/fund-staker.sh` → `phase3/register-validator.sh` → `phase3/verify.sh`.

| Piece | Value |
|---|---|
| NativeTokenStakingManager (L1) | `0xc85A0d0eD8d2c0bef4ada91ff1E6169CE0a33627` |
| ExampleRewardCalculator(100) | `0xf4b58B1df835061ad0C35FB8A435B16971d35fC6` |
| Staker (funded by bridging 110 cash→native) | `0xA3A428dAa1A0AF2A22fC5a70B9C216481627928b` |
| node1 validationID | `2KWyXbbYTA9X4Sq23EJvXdGyRkeEyAFDZ9qnnPn3qe2oaEmXa1` |

**Gate (`phase3/verify.sh`):** P-Chain `getCurrentValidators` = **2** (node0 w100, **node1 w20**);
`ValidatorManager.owner == StakingManager`; node1 **Active** (w20), node0 Active (w100),
`l1TotalWeight == 120`; node1 PoS-owner = staker (≠0, via staking) while node0 = 0 (PoA-origin);
PoAManager path reverts (handoff proven); L1 produces a block on demand and node1 stays in sync.
Leg B confirmed **`-ack-mode subnet`** is correct (the ack verified against the L1 subnet set).
**Live findings folded in:** G16 (ack signer), **G17** (proposerVM PChainHeight lag on the idle
P-Chain — advanced height via throwaway `subnet create` txs before the RegisterL1ValidatorTx).

---

> Working doc for Phase 3 (mirrors `docs/PHASE2.md`). Originally **PLANNED**;
> Designed under a **production-operations lens** (zero-downtime to the running set, governable
> handoff, retry-safe orchestration, no test-key/SPOF reliance as load-bearing), then adversarially
> reviewed against pinned source in `/opt/fde/repos`. Contract source lives under
> `icm-services/icm-contracts/avalanche/validator-manager/` (NOT `contracts/validator-manager/` — a
> citation error in the prior draft). Line numbers below are verified but **re-confirm at build**.
> Build is a separate go-ahead.

## Context / goal
Running L1 (chainId 99001): `ValidatorManager` (`VM_ADDR`) owned by `PoAManager` (`POA_ADDR`, admin
EOA); one validator (node0, weight 100, registered by the Phase-1 conversion — **non-staked**); a
working ICTT bridge so the C-Chain cash ERC-20 is the L1 native token (Phase 2). Phase 3 hands
validator-set control to a **`NativeTokenStakingManager`** (stake = the bridged native token) and
adds **node1** as a **second validator through the staking flow** (deposit stake → P-Chain round
trip), not the conversion tx.

**Done-when:** node1 is **Active in BOTH P-Chain state and the L1 `ValidatorManager`**, reached via
the StakingManager staking flow; plus we **prove the handoff** (admin/PoAManager can no longer
control the set — the StakingManager does); the running L1 **never halts** during the migration.

## Production design decisions (the operational thesis)
The prior draft was protocol-correct but operationally optimistic. The revision changes five
decisions to what a production runbook would actually require, and is explicit about what is
deferred and why.

1. **Zero-downtime to the validator set — restart node1 *only*, never the network.**
   The prior plan called `tmpnetctl restart-network`, which bounces **both** nodes and re-randomizes
   **all** dynamic ports. In production you never bounce the running validator set to onboard one
   validator — and here node0 is the **sole subnet signer** for **both** warp legs (the L1→P initiate
   *and* the P→L1 ack are verified against the L1 subnet set — see leg D), so bouncing it breaks the
   whole round trip. Instead, a small Go tool uses
   the tmpnet library's per-node restart: `tmpnet.ReadNetwork` → set node1's `track-subnets` flag →
   `node.Restart(ctx)` (`avalanchego/tests/fixture/tmpnet/node.go:193`). node0 is **never touched**.
   With per-node `RuntimeConfig.Process.ReuseDynamicPorts=true`, node1 keeps its **HTTP/RPC** port
   (`process_runtime.go:432-444` saves only `HTTPPortKey`). **Caveat (verified):** the **staking**
   port is *not* preserved (no save path; `SetDefaults` re-assigns `StakingPortKey:0`), so node1's
   staking address changes and must be refreshed wherever it is pinned: `run/env.sh` `NODE1_STAKE`,
   the sig-aggregator `manually-tracked-peers`, **and the relayer peer list** (the relayer also
   reaches node1 by staking IP, so it is re-run too — *not* "no change"). node0's entries, env's
   `NODE_URI/L1_RPC/C_RPC`, and all contract/bridge state are untouched. This replaces the plan's
   "biggest operational risk" with a contained, single-node op. Implemented: `phase3/track-node1/`
   (Go, verified to build + dry-run against the live network) + `phase3/track-node1.sh`.

2. **Stake = bridged native (the token's 3rd role).** A dedicated staker key is funded by **bridging
   cash** via `phase2/bridge.sh`. Stake **100 native** (=weight 20 at `weightToValueFactor=5e18`).
   *Production note:* the staker key here is a generated EOA persisted to `run/env.sh` for
   reproducibility; in production it is an HSM/KMS-held key and is never committed. Flagged, not
   solved (local constraint).

3. **Weight asymmetry is real and is not faked.** Churn (`ValidatorManager.sol:747`, strict `<`,
   denominator = pre-add total 100; config `MaximumChurnPercentage:20, ChurnPeriodSeconds:0` —
   `phase1/initl1/main.go:82-87`) caps a single registration at weight ≤ 20. So node1 enters at
   **voting weight 20** while its **economic stake (100 native) equals node0's nominal 100**. We
   present this honestly: bounded onboarding is the churn rail working as designed, and voting parity
   is a *lifecycle* operation, not a single tx. See **Handoff governance** below for the
   production-correct paths to parity/retirement and why neither is on the milestone path.

4. **Retry-safe, idempotent round trip — not a one-shot.** The 1-day `registrationExpiry`
   (`ValidatorManager.sol:93,357`, constant `1 days`) is treated as a deadline with margin, and the
   Go tool **checkpoints the `validationID` and per-leg state** to `run/phase3-state.json`. On
   re-run it queries on-chain truth (P-Chain `getCurrentValidators`, `ValidatorManager.getValidator`,
   the pending-registration mapping) to detect which legs already landed and **resumes** rather than
   restarting — the production posture for a multi-leg cross-chain flow that can fail mid-way.

5. **Honest scoping of the warp tooling (the real engineering cost).** `phase3/registerl1/` is
   **mostly new code**, not a reuse of `phase1/initl1`. Only the predicate-delivery tx shape
   (`initl1/main.go:150-166`), `waitMined`, key/transactor boilerplate, and the HTTP `aggregate()`
   helper transfer. The two-leg construction is a **port of**
   `icm-contracts/tests/utils/validator_manager.go:1488-1537` + `chain.go:628-648`:
   - retrieve the **unsigned** `RegisterL1Validator` msg from the `SendWarpMessage` event
     (`warp.UnpackSendWarpEventDataToMessage` — a package initl1 never imported);
   - build the `RegisterL1Validator` payload (two `PChainOwner` structs) and the
     `L1ValidatorRegistration(registered=true)` ack payload (different warp types than the conversion
     msg), incl. the protobuf justification path.
   Budgeted as new code with per-leg unit tests, **not** "reuse everything."

## Handoff governance (the irreversibility decision)
Verified facts that drive the decision:
- The handoff is **irreversible**. The only call to `ValidatorManager.transferOwnership` in the
  non-test source is `PoAManager.sol:92`; `StakingManager`/`NativeTokenStakingManager` expose **no**
  ownership passthrough and aren't `Ownable`. Once VM owner = StakingManager, ownership can never
  move again (short of a proxy upgrade, out of these contracts).
- Post-handoff, node0 (non-PoS, `owner==0`) is **reweight-frozen** (no StakingManager path reaches
  `initiateValidatorWeightUpdate` for a non-PoS validator — delegation is gated `ValidatorNotPoS`,
  `StakingManager.sol:647`) **but removable** via `forceInitiateValidatorRemoval`
  (`StakingManager.sol:262-269`): it calls VM `initiateValidatorRemoval` at `:329` **before** the
  non-PoS early-return at `:336-338`, and VM removal only requires `status==Active`
  (`ValidatorManager.sol:505-544`).

**Decision (milestone):** keep node0 (the 2-validator end-state is the stronger demonstration and
matches done-when). Register node1 via PoS; do **not** retire or down-weight node0.

**Documented production remediation (not on milestone path, rationale given):**
- *Voting parity via delegation* — node1's own weight is fixed at registration; only delegation
  raises it (`StakingManager.sol:665`). Reaching ~node0 parity needs ~400 native delegated across
  several churn-limited round trips. Demonstrates the delegation lifecycle; deferred (multi-trip,
  not needed for done-when).
- *Bootstrap-node retirement* — once a PoS quorum exists, `forceInitiateValidatorRemoval(node0)`
  yields a clean all-PoS set; but that drops to a single validator (less decentralized), so it's a
  production *option*, not the milestone goal. (Removal itself is a churn event — verify it isn't
  blocked by the 20% rail before relying on it.)
- *Governable owner* — the real production fix is to **not** hand VM ownership to a bare
  StakingManager. Own the VM via a timelock/multisig (or a migration-capable manager) so the set
  stays governable and bootstrap validators can be reweighted/migrated. The pinned contracts have no
  such layer; building one is out of scope (would mean new governance contracts). **This is the
  headline "how I'd harden it" item for the writeup/interview.**

## Key contract facts (verified — re-confirm line numbers at build)
- `NativeTokenStakingManager.initiateValidatorRegistration` (`NativeTokenStakingManager.sol:61-69`)
  is **payable**; single overload; exact params `(bytes nodeID, bytes blsPublicKey, PChainOwner
  remainingBalanceOwner, PChainOwner disableOwner, uint16 delegationFeeBips, uint64 minStakeDuration,
  address rewardRecipient)`. `msg.value` is the stake. Weight = `value/weightToValueFactor`, floored
  (`StakingManager.sol:530-538`, reverts if weight 0 or >uint64).
- `completeValidatorRegistration(uint32 messageIndex)` passes through to the ValidatorManager
  (`StakingManager.sol:520-524`).
- Handoff: `PoAManager.transferValidatorManagerOwnership(stakingManager)` (`PoAManager.sol:89-93`,
  `onlyOwner`) → `VM.transferOwnership(stakingManager)`. VM's `initiate*` entrypoints are `onlyOwner`
  (`ValidatorManager.sol:311/507/642`), so after handoff the PoAManager path reverts
  `OwnableUnauthorizedAccount` and only the StakingManager drives the set.
- Coexistence: node0 (non-PoS) is tolerated — `_isPoSValidator` false for `owner==0`
  (`StakingManager.sol:1012-1017`); `completeValidatorRegistration` never reads PoS bookkeeping, so
  node0 doesn't interfere; node0's weight 100 *is* the churn denominator that gives node1 its 20.
- A PoS validator's own weight is fixed at registration; only delegation changes it
  (`StakingManager.sol:665`).
- `rewardCalculator` must be non-zero at init (`StakingManager.sol:169-171`) but is only used at
  removal/reward (`:361`, `:879`) — not during registration. `ExampleRewardCalculator(100)` suffices.
- Per-call boundary checks are **inclusive** (strict `<` revert): `delegationFeeBips=100` vs min 100
  and `minStakeDuration=3600` vs min 3600 both pass (`StakingManager.sol:470-486`).

## Staking settings (`NativeTokenStakingManager.initialize`, struct `IStakingManager.sol:35-45`)
`manager=VM_ADDR`, `minimumStakeAmount=5e18`, `maximumStakeAmount=500e18`,
`minimumStakeDuration=3600`, `minimumDelegationFeeBips=100`, `maximumStakeMultiplier=4`,
`weightToValueFactor=5e18`, `rewardCalculator=ExampleRewardCalculator(100)`,
`uptimeBlockchainID=<L1 BLOCKCHAIN_ID hex>` (must be non-zero — `StakingManager.sol:180`).
**Init-validation dependency (verified):** `minimumStakeDuration` is checked `< manager.
getChurnPeriodSeconds()` (`StakingManager.sol:174`), **not** a constant — `3600` is valid **only
because** the deployed `churnPeriodSeconds=0`. The deploy script asserts `getChurnPeriodSeconds()
<= 3600` before init so this dependency can't silently break.

## Build steps (each step ends with a health gate; abort on failure)
- **0. Track node1 (single-node, no network bounce)** → `phase3/track-node1/` (Go) +
  `phase3/track-node1.sh`: `ReadNetwork` the live net dir; set node1
  `RuntimeConfig.Process.ReuseDynamicPorts=true` and `Flags["track-subnets"]=$SUBNET_ID`;
  `node.Restart(ctx)`; `node.WaitForHealthy`. **node0 untouched.** Then refresh **only node1's**
  staking addr in `run/env.sh` (`NODE1_STAKE`/`NODE1_URI`), the `run/sigagg-config.json`
  `manually-tracked-peers` (both nodes), **and the relayer** (re-run `phase2/start-relayer.sh` — it
  reaches node1 by staking IP); restart sig-aggregator + relayer (tmux) so they re-peer. **Gate:** L1
  still producing (node0 never stopped); node1 healthy and bootstrapped on the L1 chain; sigagg shows
  connected-stake ≥ quorum on the **L1 subnet** (node0 = 100% pre-registration → both warp legs can be
  signed). node1 as a peer is for redundancy/post-registration co-signing, not quorum.
- **A. Deploy PoS contracts** → `phase3/deploy-staking.sh` (L1, deployer `DEPLOYER_*`): verify
  artifacts + `linkReferences` (link `ValidatorMessages` at existing `LIB_ADDR` if needed — Phase-1
  G7b); `cast code` assert after each deploy; assert `VM.getChurnPeriodSeconds() <= 3600` (settings
  dependency); deploy `ExampleRewardCalculator(100)`; deploy `NativeTokenStakingManager
  (ICMInitializable.Allowed)` then `initialize(settings)`. Persist `STAKING_MANAGER`, `REWARD_CALC`.
- **B. Handoff PoA→PoS (irreversible — gated)** → `phase3/handoff.sh`:
  `PoAManager.transferValidatorManagerOwnership(STAKING_MANAGER)`. **Pre-gate:** confirm
  `STAKING_MANAGER` code present and initialized (one-way op; a wrong/zero target bricks the set).
  **Post-gate:** `VM.owner()==STAKING_MANAGER`; a probe `PoAManager.initiateValidatorRegistration`
  reverts `OwnableUnauthorizedAccount`.
- **C. Fund staker** → `phase3/fund-staker.sh` (wraps `phase2/bridge.sh`): new staker key; bridge
  110 cash → native (100 stake + gas headroom). Persist `STAKER_PK/EVM`. **Gate:** staker native
  balance ≥ stake (bridge.sh blocks until the relayer mints).
- **D. Register node1 via staking (idempotent round trip)** → `phase3/register-validator.sh` +
  `phase3/registerl1/` (Go; checkpoints to `run/phase3-state.json`, resumable):
  1. `StakingManager.initiateValidatorRegistration{value:100e18}(node1 nodeID, blsPub,
     remainingBalanceOwner=(1,[staker]), disableOwner=(1,[staker]), delegationFeeBips=100,
     minStakeDuration=3600, rewardRecipient=staker)` → emits RegisterL1Validator warp msg; capture
     `validationID` + checkpoint.
  2. Go: retrieve the unsigned `RegisterL1ValidatorMessage` from the `SendWarpMessage` event →
     aggregate with the **L1 subnet** (node0 alone = 100%) at
     **`http://127.0.0.1:8090/aggregate-signatures`** (the live route; initl1's `/v1/...` default
     404s — `api.go:25,66-67`) → signed message.
  3. `platform-cli l1 register-validator --message <signed> --pop <node1 PoP> --balance 1
     --rpc-url "$NODE_URI" --key-name ewoq --allow-insecure-http` → `RegisterL1ValidatorTx` on
     P-Chain (network-id auto-detected from the node; matches the proven `launch.sh:40,51,61`
     pattern — the prior draft omitted `--rpc-url/--allow-insecure-http` and would have hit **Fuji**).
  4. Go: construct the P-Chain ack `L1ValidatorRegistrationMessage(validationID, registered=true)`
     (source chain = P-Chain blockchainID) → aggregate with the **L1 subnet** + the
     RegisterL1Validator-preimage justification → deliver `StakingManager.completeValidatorRegistration
     (msgIndex)` via the **warp predicate** tx (reuse initl1 delivery shape). Checkpoint complete.
     **Ack signer (VERIFIED, `-ack-mode subnet` is the default):** the L1's warp precompile verifies a
     **P-Chain-sourced** message against the **L1's own subnet** validator set, never the primary
     network — hardcoded by `warpMsg.SourceChainID == PlatformChainID` at
     `subnet-evm/precompile/contracts/warp/config.go:234` ("the primary network validator set is never
     required when verifying messages from the P-chain"). So the ack is signed by the **L1 subnet**;
     **node0 alone (weight 100 of 120 ≥ 67%) suffices** — node1 need not co-sign. This matches the
     pinned `tests/utils/validator_manager.go:1488` (`l1.SubnetID` + preimage justification). `-ack-mode
     primary` is kept only as a fallback if a future config diverges. (Corrects the prior draft's
     "primary network signs the ack".)
  - Bounded by the 1-day `registrationExpiry`; resumable on failure; if expired, restart cleanly.
  - Tooling: `phase3/registerl1/` (Go, builds + unit-tests green against pinned modules; **both
    on-chain Warp legs now verified end-to-end** — the gate below passed) + `phase3/register-validator.sh`.
    (The tool's own `README.md` still carries its pre-run "STUB/UNVERIFIED" banner from the plan
    stage — treat this Results section + the live gate as authoritative; the banner is stale.)
- **E. Verify** → `phase3/verify.sh`:
  - P-Chain `getCurrentValidators(SUBNET_ID)` → **2** validators incl. node1 (connected).
  - `VM.getValidator(validationID)` → Active, weight 20; node0 Active (100); `l1TotalWeight==120`.
  - **Via staking, not conversion:** StakingManager PoS-info for node1 has `owner==staker` (≠0);
    node0's is 0 (PoA-origin).
  - **Handoff proven:** `VM.owner()==STAKING_MANAGER`; PoAManager initiate path reverts.
  - **node1 genuinely validating:** in the subnet validator set; L1 keeps producing; node1 is
    among the block producers.

## Reproduce (verified — gate passed 2026-07-01; see Results above)
`phase3/track-node1.sh` → `phase3/deploy-staking.sh` → `phase3/handoff.sh` →
`phase3/fund-staker.sh` → `phase3/register-validator.sh` → `phase3/verify.sh`. All step scripts ran
against the live chain and the gate passed (2 validators, `l1TotalWeight==120`, handoff proven —
re-confirmed live for this review).

## Files
- **New:** `phase3/{track-node1,deploy-staking,handoff,fund-staker,register-validator,verify}.sh`,
  `phase3/track-node1/` (Go, per-node restart via tmpnet lib), `phase3/registerl1/` (Go, warp round
  trip — ports `validator_manager.go`/`chain.go`, reuses initl1 predicate/aggregate/waitMined),
  `phase3/_common.sh` (sources `phase2/_common.sh`; adds `pchain`/`tup`/staking settings),
  `run/phase3-state.json` (round-trip checkpoint).
- **Modify:** `run/env.sh` (STAKING_MANAGER/REWARD_CALC/STAKER_*/VALIDATION_ID_NODE1; **only**
  NODE1_STAKE refreshed — node0 + RPCs unchanged), `run/sigagg-config.json` (node1 peer refreshed +
  added as primary peer), `docs/*`, `WRITEUP.md`.
- **Reuse:** `phase1/initl1` (predicate/aggregate/waitMined only), `phase2/bridge.sh`,
  `phase2/_common.sh`, `tools/{_common,validator-admin}.sh` (`cb58_to_hex`, PChainOwner encoding),
  `platform-cli l1`, compiled `NativeTokenStakingManager`/`ExampleRewardCalculator` artifacts.

## Cross-phase fit
- **Phase 2 reuse:** stake is bridged native (the token's 3rd role) via the existing bridge; only
  node1's sigagg peer is refreshed, nothing rebuilt.
- **Phase 4 (settlement):** unaffected — still a C-Chain→L1 cash→native payment via the same bridge;
  a 2-validator set only strengthens warp signing.
- **No downtime:** the single-node restart (step 0) is the only disruptive action and node0 stays
  up throughout; all later steps run on stable RPC.

## Adversarial review — resolved (rev 1)
Four parallel agents attacked the prior draft over pinned source; verdict: **protocol-correct,
operationally optimistic.** Fixes folded in:

| Finding | Severity | Resolution |
|---|---|---|
| initl1 "reuse everything" undersold ~70% net-new warp code | HIGH | Decision 5: scoped as new code (ports `validator_manager.go:1488-1537`/`chain.go:628-648`), per-leg tests |
| `register-validator` defaulted to **Fuji** (no `--rpc-url`) | HIGH | Step D3: add `--rpc-url "$NODE_URI" --allow-insecure-http` (proven `launch.sh` pattern) |
| Full `restart-network` bounced node0 + churned all ports | HIGH | Decision 1 + step 0: per-node `Node.Restart()`, node0 never touched; only node1 staking-addr refreshed |
| Handoff irreversibility / node0 fate mis-stated | MED | Handoff-governance section: irreversible (`PoAManager.sol:92`); node0 reweight-frozen but **removable** (`forceInitiateValidatorRemoval`) |
| sigagg path `/v1/...` 404s live | MED | Step D2: use `/aggregate-signatures` (port 8090) |
| `minimumStakeDuration` vs `getChurnPeriodSeconds()` dependency | LOW | Settings note + step-A assert `getChurnPeriodSeconds()<=3600` |
| Citations: wrong dir + stale line numbers | LOW | Path corrected to `avalanche/validator-manager/`; line numbers re-verified |
| Round trip one-shot within 1-day expiry | MED (prod) | Decision 4: checkpointed, idempotent, resumable tool |

**Reconfirmed correct (no change):** churn allows weight exactly 20 (strict `<`, denominator 100;
`ValidatorManager.sol:747`); all `StakingManagerSettings` field names incl. `uptimeBlockchainID`;
`initiateValidatorRegistration` payable + `rewardRecipient` param; boundary values inclusive; node0
coexistence safe; `registrationExpiry`=1 day; handoff `onlyOwner`-revert mechanics (matches pinned
`tests/flows/.../poa_to_pos.go`). *(Superseded:* the prior "ack needs 67% of primary = both nodes"
was wrong — `config.go:234` verifies P-Chain-sourced warp against the L1 subnet; node0 alone signs.)

## Production hardening — deferred with rationale (writeup/interview material)
- **Governable owner over a bare StakingManager** (timelock/multisig + migration-capable manager) —
  the fix for irreversibility + frozen bootstrap validator. New contracts; out of scope. *Headline
  next step.*
- **Reward/uptime path** exercised end-to-end (removal + reward accrual + uptime proofs) — milestone
  only wires + asserts it (`uptimeBlockchainID`, non-zero calculator); full exercise is the reverse
  round trip, deferred.
- **HA:** single relayer + single sig-aggregator are SPOFs; production runs redundant relayers
  (per-destination keys) + multiple aggregators behind an LB. Documented, not built.
- **Key management:** ewoq + in-repo plaintext keys are demo-only; production = HSM/KMS, no committed
  keys (esp. the staker key holding real stake).
- **Voting-parity ramp** via delegation round trips (Option B) — demonstrates the delegation
  lifecycle; deferred (multi-trip, not needed for done-when).

## Risks (verify during build; log to GOTCHAS)
- **node1 staking-port churn on restart** — verified unavoidable even with `ReuseDynamicPorts`
  (HTTP-only). Mitigated: refresh node1's sigagg peer + `NODE1_STAKE`; node0/RPCs stable.
- **Warp round trip** (event-log msg retrieval, ack reconstruction, protobuf justification, predicate
  delivery) — main engineering risk; mitigated by porting proven `validator_manager.go` patterns +
  per-leg tests + checkpointed resume.
- **Irreversible handoff** — gated pre/post (step B); wrong/zero target would brick the set.
- **Churn boundary** — weight exactly 20 allowed (strict `<`); if flaky, stake for weight 19.
- **Signing reachability** — **both** warp legs (initiate L1→P, ack P→L1) are verified against the
  **L1 subnet** set (`config.go:234`), so node0 alone (100 of 120 ≥ 67%) signs both. Ensure node0 is
  reachable by the sig-aggregator before step D; node1 reachability is redundancy, not quorum.
- **StakingManager library linking** — verify `linkReferences`; reuse `LIB_ADDR` if it links
  `ValidatorMessages`.
