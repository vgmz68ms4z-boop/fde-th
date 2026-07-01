# WRITEUP — A PoA→PoS L1 whose gas and staking token is a C-Chain ERC-20

**Status: all four phases complete and verified live (2026-07-01).** One ERC-20 "tokenized cash"
plays three roles — the L1's **gas** token, its **staking** token, and a cross-chain **settlement**
instrument. Everything runs on a local `avalanchego` tmpnet; the relayer and signature-aggregator
run in `tmux`. Supporting docs: design/decisions `docs/ARCHITECTURE.md`; per-phase detail
`docs/PHASE2.md`/`PHASE3.md`; issues `docs/GOTCHAS.md`; the canonical key map `docs/KEYS.md`;
visuals `docs/DIAGRAMS.md`; production hardening `docs/PROD-REFLECTION.md`.

## What was built & how it fits together

A 2-node primary network. **node0** is the sole L1 validator; **node1** exists first only so the
signature-aggregator can bootstrap, then becomes a *staked* validator in Phase 3. The L1 is a
subnet-EVM chain (**chainId 99001**) whose genesis bakes the precompiles later phases need — **Native
Minter** (admin = the dedicated deployer key) and **Warp** (quorum 67) — so no re-genesis is ever
required. Full topology and resource map: `docs/DIAGRAMS.md` §1–§2.

```mermaid
flowchart LR
  subgraph C["C-Chain"]
    cash["cash ERC-20 (1e28)"] --> home["ERC20TokenHome (locks)"]
  end
  subgraph L["L1 (chainId 99001)"]
    remote["NativeTokenRemote (mints)"] --> minter["Native Minter precompile"]
    poa["PoAManager"] --> vm["ValidatorManager"]
    stk["StakingManager"] -. "owns after Phase 3" .-> vm
  end
  home <==>|"ICTT: lock ⇄ mint  (relayer + sig-aggregator, tmux)"| remote
  vm <-->|"Warp: convert / register / ack"| P["P-Chain"]
```

- **Validator manager (L1).** `ValidatorManager` gates the validator set by its `owner`. A thin
  `Ownable` `PoAManager` owns it, so PoA control is `admin key → PoAManager → ValidatorManager`.
  Deployed directly (no proxy): the PoA→PoS handoff is an *ownership transfer*, not an upgrade.
- **P-Chain ↔ L1 link.** `ConvertSubnetToL1` registers node0 and records the manager address;
  `initializeValidatorSet` ingests the P-Chain conversion Warp message (aggregated by the
  sig-aggregator, delivered via the Warp tx predicate) to load that set into the contract.
- **Bridge (ICTT).** `ERC20TokenHome` on the C-Chain *locks* cash; `NativeTokenRemote` on the L1
  *mints* matching native through the Native Minter precompile. The `icm-relayer` carries messages
  both ways. Four isolated keys (deployer / ewoq / relayer / staker) keep P-Chain authority,
  C-Chain custody, L1 deployment, and message delivery on separate accounts — see `docs/KEYS.md`.

## Key decisions & tradeoffs

**Gas-token mechanism (Phase 2).** The native gas asset is minted by the genesis-trusted Native
Minter; connecting a C-Chain ERC-20 to it is an Interchain Token Transfer. The remote is granted
minter rights at runtime (`setEnabled`) — the deployer is the genesis minter admin — so genesis
stays untouched. Cash is 18-decimal ⇒ **1 cash = 1 native**, no scaling. On the register handshake
the home computes `collateralNeeded` (`1e26`, the genesis native it must back); ewoq locks that much
cash via `addCollateral`, and from then **every bridge-minted native is backed 1:1 by locked cash**.
Infra (keyless deployer, relayer gas) is funded by plain transfers, never `mintNativeCoin`, to keep
the reserve exact. *Verified live:* `remote.getTotalMinted` Δ == home cash-locked Δ; a fresh 0-native
account funded only by the bridge pays its own L1 gas, debited exactly `value + gasUsed·gasPrice`.

**PoA→PoS conversion (Phase 3).** Control moves with a single
`PoAManager.transferValidatorManagerOwnership(StakingManager)` — the `ValidatorManager.owner` becomes
the `NativeTokenStakingManager` (stake = the L1's native token, `weightToValueFactor = 5e18`), so
every set-changing entrypoint is now `onlyOwner`-gated to it and the old admin→PoAManager path
reverts. This is **one-way** (the StakingManager isn't `Ownable`), so `handoff.sh` gates it pre and
post. *The staking round trip:* the staker (funded by bridging 110 cash→native) calls
`initiateValidatorRegistration{value: 100e18}` → the emitted `RegisterL1Validator` Warp message is
signed by the **L1 subnet** set (node0 = 100 of 120 ≥ 67%) → `platform l1 register-validator` submits
the `RegisterL1ValidatorTx` to the P-Chain → the P-Chain's `registered=true` ack (again L1-subnet
signed) is delivered to `completeValidatorRegistration` via the Warp predicate, marking node1 Active.
The two Warp legs are driven by a small Go tool (`phase3/registerl1/`) that checkpoints to
`run/phase3-state.json` so they're idempotent within the 1-day expiry.

```mermaid
sequenceDiagram
    autonumber
    participant Admin as admin key
    participant PoA as PoAManager
    participant VM as ValidatorManager
    participant Stk as StakingManager
    participant Staker as staker (node1)
    participant P as P-Chain
    Admin->>Stk: deploy + initialize(VM)
    Admin->>PoA: transferValidatorManagerOwnership(Stk)
    PoA->>VM: transferOwnership(Stk)
    Note over VM: one-way — admin→PoA path now reverts
    Staker->>Stk: leg A — initiateValidatorRegistration value 100e18 (Warp → P-Chain)
    P-->>Stk: leg B — L1ValidatorRegistration registered=true (Warp ack → complete)
    Note over VM: node1 Active — weight 20 (churn-capped), l1TotalWeight = 120
```

**node1 enters at weight 20, not parity.** The churn rail (`maxChurn 20%`) caps a single registration
at 20% of current total, so 100 native → weight 20 while node0 stays at 100. The *economic* stake
(100 native) equals node0's nominal weight; voting parity is a lifecycle op (repeated delegation),
deliberately out of scope. This is the rail working as designed, disclosed honestly.

**Ownership isolation.** A dedicated deployer key (not ewoq) keeps L1 addresses deterministic from
nonce 0 — the conversion must commit the manager's *precomputed* address before any block exists, so
a shared key risks a nonce-shifting stray tx. The `ValidatorMessages` library is linked at its
precomputed nonce-1 address so the manager still lands at nonce 0.

## What works / what doesn't

**Works (each re-verified live for this writeup):**
- **Phase 1** — L1 produces blocks on demand; exactly one validator in P-Chain state and the contract
  (weight 100); admin controls the set via the PoAManager ownership chain. Gate: `phase1/verify.sh`
  (now a true asserting gate — it *fails* on any mismatch and refuses to false-pass a post-Phase-3
  chain).
- **Phase 2** — bridged cash is the native gas asset; `getIsCollateralized() == true`; cash supply
  `1e28`, `~1e26` locked. Gate: `phase2/verify.sh`.
- **Phase 3** — 2 validators (node0 = 100, node1 = 20), `l1TotalWeight = 120`,
  `ValidatorManager.owner == StakingManager`; node1 arrived via staking (its StakingManager PoS-owner
  is the staker ≠ 0; node0's is 0). Gate: `phase3/verify.sh`.
- **Phase 4** — a fresh payer (C-Chain) pays a fresh payee (L1): forward 10 cash→native, return 4
  native→cash, net −6, staying fully collateralized; re-runnable with new accounts. Gate:
  `phase4/verify.sh`.

**Doesn't / caveats.** Two validators (one dominant, reweight-frozen after handoff) give no real
Byzantine fault tolerance; the reward/uptime/slashing path is wired but unexercised
(`ExampleRewardCalculator` is a toy). **Rewards vs peg:** Phase-3 staking rewards would mint native by
design, so the invariant is *bridge-reserve-exact*, not total-supply 1:1 — a deliberate, flagged
tension. All demo shortcuts (single-key custody, trusted genesis pre-mint, self-run 2-node network)
are catalogued with production changes in `docs/PROD-REFLECTION.md`.

## Runbook (minimal reproduction)

Prereqs (one-time): subnet-evm plugin built into `run/plugins/<vmID>`; `forge build` in `contracts/`;
`run/deployer.hex` present. Each phase builds on the running previous one; `run/env.sh` (regenerated
by `launch.sh`) holds all IDs/addresses. Start the sig-aggregator in `tmux` after Phase 1 deploy.

```bash
cd ~/work
# Phase 1 — PoA L1 with one validator
bash phase1/launch.sh && bash phase1/deploy.sh
tmux new -d -s sigagg "/opt/fde/repos/icm-services/build/signature-aggregator --config-file run/sigagg-config.json"
source run/env.sh && run/initl1 -l1-rpc "$L1_RPC" -evm-chain-id 99001 -key "$DEPLOYER_PK" \
  -vm "$VM_ADDR" -admin "$POA_ADDR" -subnet-id "$SUBNET_ID" -blockchain-id "$BLOCKCHAIN_ID" \
  -network-id 88888 -node-id "$NODE_ID" -bls-pub "$BLS_PK" -weight 100 \
  -agg-url http://127.0.0.1:8090/aggregate-signatures
VID=$(curl -s -X POST --data "{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"platform.getCurrentValidators\",\"params\":{\"subnetID\":\"$SUBNET_ID\"}}" -H 'content-type:application/json' "$NODE_URI/ext/bc/P" | jq -r '.result.validators[0].validationID')
bash phase1/verify.sh "$VID"     # asserts every P1 gate; exits 1 on any mismatch (tools/validators.sh for a human view)

# Phase 2 — make the C-Chain ERC-20 the L1's native gas token
bash phase2/deploy-teleporter.sh && bash phase2/deploy-ictt.sh
bash phase2/start-relayer.sh && bash phase2/register-collateralize.sh
bash phase2/verify.sh

# Phase 3 — PoA→PoS + a staked 2nd validator
bash phase3/track-node1.sh && bash phase3/deploy-staking.sh && bash phase3/handoff.sh
bash phase3/fund-staker.sh
#   if the P-Chain is idle, advance it past the conversion height first (GOTCHAS G17)
bash phase3/register-validator.sh && bash phase3/verify.sh

# Phase 4 — settle a cross-chain payment (the demonstration)
bash phase4/verify.sh            # fresh payer/payee; forward+return; prints both-chain balances
bash phase4/settle.sh forward <payer_pk> <payee_l1_addr> <amountWei>   # reusable one-way primitive
```

## Next steps with more time

1. **Custody & governance** — move the deployer/minter-admin/staker keys to HSM/multisig; own the
   ValidatorManager via a timelock/multisig (not a bare StakingManager) so the set stays governable.
2. **Resolve rewards vs peg** — either mint rewards from a pre-funded pool or account for reward
   issuance in the collateral model, restoring a single clean invariant.
3. **Real decentralization/BFT** — ramp node1 to voting parity via delegation round trips; add more
   validators; exercise the reward/uptime/removal path with a real reward calculator.
4. **Remove trusted shortcuts** — drop the unbacked genesis pre-mint; HA relayers/aggregators;
   contract audits. Full severity-ranked backlog: `docs/PROD-REFLECTION.md`.
