# WRITEUP — PoA L1 with a C-Chain ERC-20 as the future gas/stake token

> Status: **Phases 0–4 complete** — the full build (PoA L1 → C-Chain ERC-20 as the native gas token
> via ICTT → PoA➜PoS handoff + a 2nd validator staked through the P-Chain round trip → cross-chain
> settlement both ways). Detail in `docs/` (`ARCHITECTURE.md`, `ROADMAP.md`, `GOTCHAS.md`,
> `REQUIREMENTS.md`, `PHASE2.md`/`PHASE3.md` for full per-phase plans + reviews + as-built results,
> and `PROD-REFLECTION.md` for the production-hardening analysis); scripts in `phase1/`–`phase4/`;
> operator tooling in `tools/`.

## What was built
A local Avalanche network (avalanchego `tmpnet`) with a **subnet-EVM L1** (chainId 99001) running
under **Proof-of-Authority**: a single validator whose membership is controlled by an admin key
through the validator-manager contracts. The L1's genesis already bakes in the precompiles the
later phases need (Native Minter + Warp), so the same chain can become the home of the bridged
ERC-20 gas token without re-genesis.

### How the components fit
- **Network:** a 2-node primary network via `tmpnetctl`. **node0** is the sole **L1 validator**;
  **node1** exists only so the signature-aggregator can bootstrap (its app-request network needs a
  reachable primary peer, which a single-node network can't provide). The L1 validator set is
  therefore still exactly one.
- **VM plugin:** subnet-evm built from the pinned `graft/subnet-evm` source and installed under the
  VM ID used at chain creation.
- **Validator manager (on the L1):**
  - `ValidatorManager` — the core contract; the validator set is gated by its **owner**.
  - `PoAManager` — thin `Ownable` wrapper that *owns* the ValidatorManager. The **admin key owns
    the PoAManager**, so the control chain is `admin key → PoAManager → ValidatorManager`.
  - Deployed directly (no proxy): the PoA→PoS handoff is an *ownership transfer*, not an upgrade.
- **P-chain ↔ L1 link:** `ConvertSubnetToL1` registers node0 as the L1 validator and records the
  ValidatorManager address; `initializeValidatorSet` ingests the P-chain `SubnetToL1Conversion`
  Warp message (aggregated by the signature-aggregator, delivered via the Warp tx predicate) to
  load that set into the contract.

### Phase 2 — the ERC-20 becomes the native gas token (ICTT)
The C-Chain "tokenized cash" ERC-20 is bridged to the L1 so that it *is* the native gas asset:
- **Teleporter base layer:** `TeleporterMessenger` (deployed at its fixed universal address via
  Nick's keyless method, from local pinned fixtures — no external downloads) + a `TeleporterRegistry`
  on **both** the C-Chain and the L1.
- **ICTT pair:** `ERC20TokenHome` on the C-Chain *locks* cash; `NativeTokenRemote` on the L1 *mints*
  matching native through the **Native Minter precompile** (the remote is granted minter rights at
  runtime via `setEnabled` — the deployer is the genesis minter admin). 18-dec cash ⇒ 1 cash = 1
  native, no scaling.
- **ICM relayer** (prebuilt binary, tmux): carries messages both ways and self-aggregates Warp
  signatures. The register handshake (L1→C) and token transfers (C→L1) both flow through it.
- **Handshake:** the remote `registerWithHome` (relayed L1→C) → the home computes
  `collateralNeeded` (= 1e26, the genesis native it must back) → ewoq locks that much cash via
  `addCollateral` → sends are unblocked. From then on every bridge-minted native is backed 1:1 by
  cash locked in the home.

### Phase 3 — PoA➜PoS handoff + a staked validator
The same ERC-20 now also **secures the validator set**: a `NativeTokenStakingManager` takes control
of the L1, and a 2nd validator (**node1**) joins by *staking bridged native*, through the full
P-Chain round trip — not the conversion tx.
- **Move control admin ➜ StakingManager.** Deploy `NativeTokenStakingManager` (stake = the L1's
  native token; `weightToValueFactor = 5e18`) and `initialize` it against the existing
  `ValidatorManager`. Control moves with a single **`PoAManager.transferValidatorManagerOwnership
  (StakingManager)`** — the ValidatorManager's `owner` becomes the StakingManager, so every
  set-changing entrypoint is now `onlyOwner`-gated to it. The old `admin key → PoAManager` path
  reverts `OwnableUnauthorizedAccount` from then on. This is a one-way ownership transfer (no
  contract path back), so the step is gated pre (target has code + is initialized for this VM) and
  post (owner moved + PoAManager path reverts).
- **Stake is bridged native.** A dedicated staker key is funded by **bridging 110 cash → native**
  (`phase2/bridge.sh`) — the token's third role, on the same rails as Phase 2. node1 then stakes
  100 native.
- **The staking round trip (L1 ↔ P-Chain).** `NativeTokenStakingManager.initiateValidatorRegistration
  {value: 100e18}` emits a `RegisterL1Validator` Warp message → the signature-aggregator signs it
  with the **L1 subnet** set → `platform l1 register-validator` submits the `RegisterL1ValidatorTx`
  to the P-Chain → the P-Chain's `L1ValidatorRegistration(registered=true)` ack is signed (again by
  the L1 subnet) and delivered to **`completeValidatorRegistration`** via the Warp tx predicate,
  which marks node1 **Active** in the ValidatorManager. A small Go tool (`phase3/registerl1/`,
  reusing the Phase-1 aggregate/predicate/waitMined code) drives both Warp legs and checkpoints to
  `run/phase3-state.json` so the two legs are idempotent/resumable inside the 1-day expiry.
- **node1 genuinely validates** — before registering it was made to *track* the subnet via a
  **single-node restart** (`phase3/track-node1/`, using the tmpnet library) that never bounces node0
  (the sole subnet signer for both Warp legs) and preserves its RPC port.

### Phase 4 — settle a cross-chain payment (both ways)
The three token roles come together: the ERC-20 moves as a **settlement instrument**. A distinct
**payer** on the C-Chain pays a distinct **payee** on the L1, and the demo goes **both directions**:
- **Forward (C→L1):** payer `approve`s + `ERC20TokenHome.send`s **10 cash**; the relayer delivers and
  `NativeTokenRemote` mints **10 native** to the payee — who started at **0** (funded only by the
  bridge). The payee's native is genuinely **spendable**: it pays its own L1 gas in the next step.
- **Return (L1→C):** the payee `NativeTokenRemote.send{value: 4}`s back; the relayer delivers and
  `ERC20TokenHome` **releases 4 cash** to the payer. **Initial (10) > return (4)** so the payee keeps
  enough native to fund the return *and* its gas — this leg exercises native→cash **redemption**, the
  reverse of the peg.
- **Proof (both chains, before/after):** payer C-Chain cash net **−6**, payee L1 native **≈ +6**
  (minus gas), home cash-locked **+6** (net collateral backing the payee's native), remote
  `getTotalMinted` +10 (gross — burns aren't subtracted), still fully collateralized.
- `phase4/verify.sh` provisions **fresh** payer/payee each run and prints wallet addresses + balances
  on both chains before/after each leg, so it's **re-runnable** (verified over 3 consecutive runs);
  `phase4/settle.sh` is a reusable one-way primitive.

## Key decisions & tradeoffs
- **PoAManager wrapper** (vs. admin EOA owning the manager directly): it's the repo's documented
  PoA→PoS migration path, so Phase 3 is a single `transferValidatorManagerOwnership` call. Costs
  one extra contract.
- **Deploy the manager post-launch against a *precomputed* address** (vs. predeploying it in
  genesis): an L1 chain won't produce blocks until it has a validator, but conversion must commit
  the manager's address up front. We precompute `address = f(deployer, nonce 0)`, convert against
  it, then deploy to exactly that address. Clean and no genesis bytecode surgery — but it couples
  the deploy to a fixed nonce order (the `ValidatorMessages` library is linked at its precomputed
  nonce-1 address so the manager can still land at nonce 0). See `docs/GOTCHAS.md` G7/G7b.
- **Dedicated deployer key** (not the well-known `ewoq`): keeps the L1 contract addresses
  deterministic and isolated from the P-chain signer and the future relayer key. It's funded in
  genesis and set as the **Native Minter admin** (the account that will grant minter rights to the
  ICTT remote in Phase 2). `ewoq` remains the P-chain signer.
- **Genesis baked for later phases:** Native Minter (`adminAddresses=[deployer]`) and Warp
  (`quorumNumerator 67`) are enabled at genesis (immutable), with a post-Durango genesis timestamp
  (a `0` timestamp leaves the chain pre-Durango, where the Shanghai `PUSH0` opcode is rejected —
  G7c).
- **Phase 2 built on the running L1 — no re-genesis** (a subnet converts only once; the remote gets
  minter rights at runtime, so genesis is untouched). The adversarial-review idea of shrinking the
  genesis native alloc was *rejected* for this reason; instead the cash supply (1e28) is sized to
  back all three roles, locking 1e26 as collateral.
- **`initialReserveImbalance` = genesis native (1e26), funded by transfers not mints.** The bridge
  has no awareness of native minted outside it, so all infra (keyless deployer, relayer gas) is
  funded by plain transfers from the deployer's balance — keeping the bridge **reserve-exact**.
  Base-fee burning only *reduces* circulating native, so 1e26 is a safe upper bound. (Phase 3
  staking rewards will mint native by design — a deliberate separate issuance the bridge doesn't
  track.)
- **`ewoq` is the C-Chain operator/cash holder** (the dedicated deployer has no C-Chain balance);
  a **dedicated relayer key** signs deliveries, with **both** primary nodes tracked so the embedded
  aggregator reaches quorum on both signing subnets. See `docs/GOTCHAS.md` G12–G15.
- **(P3) node1 enters at churn-capped voting weight 20, not parity.** The ValidatorManager's churn
  rail (`maxChurn 20%`, `churnPeriodSeconds 0`) caps a single registration at 20% of the current
  total, so 100 native → weight 20 while node0 stays at 100. The *economic* stake (100 native)
  equals node0's nominal weight; voting parity is a lifecycle operation (repeated delegation round
  trips), deliberately out of scope for the milestone. The asymmetry is the rail working as designed,
  not a bug.
- **(P3) The P→L1 ack is signed by the L1 subnet, not the primary network.** Verified against the
  Warp precompile: a message whose source is the P-Chain is verified against the *receiving L1's own*
  subnet validator set (`subnet-evm .../warp/config.go:234`, independent of `requirePrimaryNetworkSigners`).
  So node0 alone (100 of 120) signs both legs — no primary-network quorum needed. (`docs/GOTCHAS.md` G16.)
- **(P3) The handoff is irreversible and leaves node0 reweight-frozen.** Only `PoAManager` can move
  ValidatorManager ownership, and it loses ownership in the act; afterward the StakingManager can
  *remove* node0 (`forceInitiateValidatorRemoval`) but cannot reweight it (it's non-PoS). The
  production-grade fix — own the manager via a timelock/multisig instead of a bare StakingManager so
  the set stays governable — is noted as the headline hardening step (`docs/PHASE3.md`).

## What works / what doesn't
**Works (verified — `phase1/verify.sh`):** L1 produces blocks; **exactly one validator** in both
P-chain state (`getCurrentValidators` = 1, weight 100) and the contract (`getValidator` Active,
`l1TotalWeight` 100); **admin controls the set** — a non-owner or the bare admin EOA calling the
manager directly reverts `OwnableUnauthorizedAccount`, while the admin **via PoAManager** passes
both ownership gates (only a churn business-rule stops the no-op).

**Works (verified — `phase2/verify.sh`):** the gas-token gate. A fresh L1 account (0 native) is
funded *only* by bridging 5 cash C→L1 (the relayer mints 5 native), then sends an L1 tx and is
debited exactly `value + gasUsed·effectiveGasPrice` — proving gas was paid from the bridged
balance. Cross-checks: remote `getTotalMinted` Δ == cash locked in the home Δ == 5e18;
`getIsCollateralized() == true`. The relayer connected to ≥67% stake on both signing subnets.

**Works (verified — `phase3/verify.sh`):** PoA➜PoS. The ValidatorManager `owner` is the
StakingManager and the `admin → PoAManager` path reverts (control moved). **Two** validators now
exist in both P-Chain state (`getCurrentValidators` = 2) and the contract: node0 Active (weight 100)
+ **node1 Active (weight 20)**, `l1TotalWeight = 120`. node1 arrived **via staking, not conversion**
— its StakingManager PoS-owner is the funded staker (≠0) while node0's is 0 (PoA-origin). The L1
keeps producing blocks and node1 stays in sync (genuinely validating). Live hurdle: on the idle
P-Chain the `RegisterL1ValidatorTx` first failed Warp verification because the preferred block's
proposerVM P-Chain height lagged below the conversion height (empty validator set); advancing the
P-Chain a few blocks fixed it (`docs/GOTCHAS.md` G17).

**Works (verified — `phase4/verify.sh`, repeatable):** a cross-chain settlement, both ways. A fresh
payer (C-Chain) pays a fresh payee (L1) 10 cash→native; the payee (starting at 0, funded only by the
bridge) then pays 4 native→cash back to the payer, covering its own L1 gas from the bridged native.
Both-chain balances prove it (payer −6 cash, payee ≈+6 native, home cash-locked +6, collateralized);
re-running provisions new accounts and settles again.

**Caveat:** `tools/validator-admin.sh` performs only the L1-side `initiate*` of validator ops;
completing them needs the P-chain round trip (now available in `phase3/`). Production-hardening gaps
(custody, governance, rewards-vs-peg, HA, audits) are catalogued in `docs/PROD-REFLECTION.md`.

## Runbook (reproduce Phase 1)
Prereqs (Phase 0, one-time): subnet-evm plugin built into `run/plugins/<vmID>`; contracts compiled
(`forge build` in `contracts/`); `run/deployer.hex` present. Then:
```bash
cd ~/work
bash phase1/launch.sh          # network → subnet → track → chain → ConvertSubnetToL1
bash phase1/deploy.sh          # ValidatorManager(0) + ValidatorMessages(1) + PoAManager(2)
# signature aggregator (tmux):
tmux new -d -s sigagg "/opt/fde/repos/icm-services/build/signature-aggregator --config-file run/sigagg-config.json"
source run/env.sh
run/initl1 -l1-rpc "$L1_RPC" -evm-chain-id 99001 -key "$DEPLOYER_PK" \
  -vm "$VM_ADDR" -admin "$POA_ADDR" -subnet-id "$SUBNET_ID" -blockchain-id "$BLOCKCHAIN_ID" \
  -network-id 88888 -node-id "$NODE_ID" -bls-pub "$BLS_PK" -weight 100 \
  -agg-url http://127.0.0.1:8090/aggregate-signatures
# verify (validationID from: tools/validators.sh):
VID=$(curl -s -X POST --data "{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"platform.getCurrentValidators\",\"params\":{\"subnetID\":\"$SUBNET_ID\"}}" -H 'content-type:application/json' "$NODE_URI/ext/bc/P" | jq -r '.result.validators[0].validationID')
bash phase1/verify.sh "$VID"
```
Operate/inspect with `tools/` (e.g. `tools/status.sh`, `tools/validators.sh`, `tools/watch.sh blocks`).
Note: tmpnet ports are dynamic; `run/env.sh` is regenerated by `launch.sh`.

## Runbook (reproduce Phase 2 — on the running Phase-1 L1)
```bash
cd ~/work
bash phase2/deploy-teleporter.sh      # TeleporterMessenger + Registry on C-Chain + L1
bash phase2/deploy-ictt.sh            # ExampleERC20 + ERC20TokenHome (C) ; NativeTokenRemote + setEnabled (L1)
bash phase2/start-relayer.sh          # dedicated key, fund, write config, launch relayer in tmux
bash phase2/register-collateralize.sh # registerWithHome -> addCollateral (collateralNeeded -> 0)
bash phase2/verify.sh                 # GATE: fresh payee funded by bridge pays its L1 gas
# bridge cash -> native to any L1 address, reusable in phases 3/4:
bash phase2/bridge.sh <recipient> <amountWei>
```
Addresses land in `run/env.sh`; the relayer runs in tmux session `relayer` (log `run/relayer.log`).

## Runbook (reproduce Phase 3 — on the running Phase-1/2 L1)
```bash
cd ~/work
bash phase3/track-node1.sh        # node1 tracks the subnet (single-node restart; node0 untouched)
bash phase3/deploy-staking.sh     # NativeTokenStakingManager + ExampleRewardCalculator, initialize
bash phase3/handoff.sh            # transferValidatorManagerOwnership(PoAManager -> StakingManager) [IRREVERSIBLE, gated]
bash phase3/fund-staker.sh        # bridge 110 cash -> native to a fresh staker key
# If the P-Chain is idle, advance it past the conversion height so the register tx verifies (G17):
#   /opt/fde/repos/platform-cli/platform subnet create --rpc-url "$NODE_URI" --key-name ewoq --allow-insecure-http   # x2
bash phase3/register-validator.sh # leg A initiate -> platform-cli register -> leg B complete (idempotent)
bash phase3/verify.sh             # GATE: node1 Active in P-Chain AND ValidatorManager, via staking
```
node1's BLS/PoP are read live from `info.getNodeID`; state checkpoints to `run/phase3-state.json`.
Full design + adversarial review + as-built results: `docs/PHASE3.md`.

## Runbook (reproduce Phase 4 — on the running L1, relayer up)
```bash
cd ~/work
bash phase4/verify.sh          # fresh payer/payee; forward 10 cash->native then return 4 native->cash;
                               # prints wallet addresses + both-chain balances before/after; asserts the gate.
# reusable one-way settlements between explicit accounts:
bash phase4/settle.sh forward <payer_pk> <payee_l1_addr> <amountWei>   # C-Chain cash -> L1 native
bash phase4/settle.sh return  <payee_pk> <payer_c_addr>  <amountWei>   # L1 native -> C-Chain cash
```
Amounts overridable via `P4_INITIAL`/`P4_RETURN`. Requires the Phase-2 relayer (tmux `relayer`) up.

## Next steps
- **Production hardening:** the full analysis — from the C‑P‑X launch through Phase 3 — is in
  `docs/PROD-REFLECTION.md` (custody/keys → HSM/multisig, remove the trusted genesis pre-mint,
  resolve rewards-vs-peg, governance-owned upgradeable manager, HA relayers, audits), with a
  P0/P1/P2 backlog.
- **Hardening (from Phase 3):** own the ValidatorManager via a timelock/multisig (not a bare
  StakingManager) so the set stays governable; ramp node1 to voting parity via delegation; exercise
  the reward/uptime path (validator removal + reward accrual). See `docs/PHASE3.md`.
- **Production-readiness reflection:** `docs/PROD-REFLECTION.md` traces the whole build from the
  C‑P‑X launch through Phase 3 and maps every demo shortcut to its production change (custody/keys,
  the trusted genesis pre-mint, the rewards-vs-peg conflict, governance/upgradeability, HA, audits),
  with a severity-ranked backlog.
- Full per-phase design + adversarial review + as-built results: `docs/PHASE2.md`, `docs/PHASE3.md`.
