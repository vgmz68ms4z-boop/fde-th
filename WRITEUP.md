# WRITEUP — A PoA→PoS L1 whose gas and staking token is a C-Chain ERC-20

**Status: all four phases complete and verified live (2026-07-01).** One ERC-20 "tokenized cash"
plays three roles — the L1's **gas** token, its **staking** token, and a cross-chain **settlement**
instrument. Everything runs on a local `avalanchego` tmpnet; the relayer and signature-aggregator
run in `tmux`.

## Assumptions

- **Local, single-operator environment.** A self-launched **2-node tmpnet** (C/P/X primary network),
  not Fuji/mainnet — so we own genesis and the P-Chain. node1 exists first only so the
  signature-aggregator can bootstrap (`info.peers` is empty on a 1-node net), then becomes a *staked*
  validator in Phase 3.
- **Pinned tooling only.** Only the repos in `/opt/fde/repos` at their pinned versions; **no
  `avalanche-cli`** or turnkey L1 launcher — genesis, L1 conversion, and the validator manager are
  configured directly.
- **"Cash" is a demo ERC-20** (`ExampleERC20`, 18-decimal, supply `1e28`) standing in for tokenized
  cash. 18 decimals ⇒ **1 cash = 1 native**, no scaling.
- **Demo custody & trust.** A trusted genesis pre-mint (`1e26` native) is treated as backed by locking
  `1e26` cash; keys are the well-known `ewoq` and in-repo plaintext deployer/staker keys.
- **The peg invariant is bridge-reserve-exact, not total-supply 1:1.** Base-fee burn and (later)
  staking rewards are deliberate, flagged exceptions — see *Key decisions*.

## What was built & how it fits together

A subnet-EVM L1 (**chainId 99001**) whose genesis bakes the precompiles later phases need — **Native
Minter** (admin = the dedicated deployer key) and **Warp** (quorum 67) — so no re-genesis is ever
required. Four isolated keys (deployer / ewoq / relayer / staker) keep P-Chain authority, C-Chain
custody, L1 deployment, and message delivery on separate accounts (`docs/KEYS.md`).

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

- **Validator manager.** `ValidatorManager` gates the set by its `owner`; a thin `Ownable`
  `PoAManager` owns it (PoA control = `admin key → PoAManager → ValidatorManager`). Deployed direct,
  no proxy — the PoA→PoS handoff is an *ownership transfer*, not an upgrade.
- **Bridge (ICTT).** `ERC20TokenHome` on the C-Chain *locks* cash; `NativeTokenRemote` on the L1
  *mints* matching native via the Native Minter precompile; the `icm-relayer` carries both ways.

Per-phase design and as-built detail: `docs/PHASE2.md` / `docs/PHASE3.md`; topology: `docs/DIAGRAMS.md`;
reproduction runbook: `README.md`.

## Key decisions & tradeoffs

**Gas-token mechanism (Phase 2).** The remote is granted minter rights at runtime (`setEnabled`) so
genesis stays untouched. On register, the home computes `collateralNeeded` (`1e26`), ewoq locks that
cash, and from then **every bridge-minted native is backed 1:1 by locked cash**; infra is funded by
plain transfers, never `mintNativeCoin`, to keep the reserve exact. *Verified live:*
`remote.getTotalMinted` Δ == home cash-locked Δ.

**PoA→PoS conversion (Phase 3).** Control moves with a single
`PoAManager.transferValidatorManagerOwnership(StakingManager)` — every set-changing entrypoint becomes
`onlyOwner`-gated to the `NativeTokenStakingManager` and the old admin path reverts. It is **one-way**
(the StakingManager isn't `Ownable`), so `handoff.sh` gates it pre and post.

**The validator-weight finding (the strongest insight from the build).** After a full two-leg Warp
staking round trip — the staker locks 100 native, the L1 subnet signs `RegisterL1Validator`, the
P-Chain processes `RegisterL1ValidatorTx`, and its signed ack completes the registration — node1
enters at **weight 20** while node0 stays at **100**, so `l1TotalWeight = 120` and **node0 holds ~83%
of the weight to node1's ~17%.** Two independent limits compound to produce this:
1. **Conversion weight.** node0 was registered at the bootstrap conversion with a nominal weight of
   100, not derived from locked stake.
2. **Stake-to-weight factor.** `weightToValueFactor = 5e18` maps the staker's `100e18` native to
   weight `100e18 / 5e18 = 20`.
3. **20% churn cap.** `maximumChurnPercentage = 20` independently caps any single registration to 20%
   of the current total (20% of 100 = 20).

This proves the **staking mechanism works end to end** — a new validator joined by locking real stake
through the P-Chain round trip — but it is **not real Byzantine fault tolerance yet**. A dominant node
holding ~83% of weight can unilaterally meet any quorum. Real BFT security needs **≥4 roughly-equal
validators, none over ~1/3 of total weight**; getting there is a lifecycle exercise (below), not a
protocol gap. Disclosed honestly rather than papered over.

**Ownership isolation.** A dedicated deployer key (not ewoq) keeps L1 addresses deterministic from
nonce 0 — the conversion must commit the manager's *precomputed* address before any block exists, so
a shared key risks a nonce-shifting stray tx.

## What works — the four "done when" gates (each re-verified live)

- **Phase 1** — L1 produces blocks on demand; exactly one validator in P-Chain state and the contract
  (weight 100); admin controls the set via the PoAManager chain. Gate: `phase1/verify.sh`.
- **Phase 2** — bridged cash is the native gas asset; `getIsCollateralized() == true`; cash supply
  `1e28`, `~1e26` locked. Gate: `phase2/verify.sh`.
- **Phase 3** — 2 validators (node0 = 100, node1 = 20), `l1TotalWeight = 120`,
  `ValidatorManager.owner == StakingManager`; node1 arrived via staking (its PoS-owner is the staker).
  Gate: `phase3/verify.sh`.
- **Phase 4** — a fresh C-Chain payer pays a fresh L1 payee: forward 10 cash→native, return 4
  native→cash, net −6, staying fully collateralized; re-runnable. Gate: `phase4/verify.sh`.

**Caveats.** Two validators (one dominant, reweight-frozen) give no real BFT; the
reward/uptime/slashing path is wired but unexercised (`ExampleRewardCalculator` is a toy); and Phase-3
staking rewards mint native, so the invariant is *bridge-reserve-exact*, not total-supply 1:1 (a
flagged tension). All demo shortcuts and their production changes are in `docs/PROD-REFLECTION.md`.

## Next steps with more time

1. **Real decentralization / BFT — the grow-then-remove path.** Ramp to **≥4 roughly-equal
   validators** (none over ~1/3 of weight) by *adding* new staked validators and *then removing*
   node0 — because post-handoff node0 is **reweight-frozen** (removable, not down-weightable), so it
   can't simply be reduced to parity. Exercise the reward/uptime/removal lifecycle with a real reward
   calculator.
2. **Dockerise the stack** — node(s), relayer, aggregator, and tooling in containers for a
   reproducible, supervised, multi-node deployment, retiring the tmux + dynamic-port tmpnet.
3. **Resolve rewards vs peg** (`docs/PROD-REFLECTION.md` §3c) — pay staking rewards from a pre-funded
   bridged pool or a separate token so minting rewards doesn't dilute the reserve-exact backing.
4. **CREATE2 deterministic deploys** instead of nonce-coupled ordering, removing the precompute /
   nonce-1-link fragility.
5. **Custody & governance** — HSM/multisig for every key; own the ValidatorManager via a
   timelock/multisig rather than a bare StakingManager so the set stays governable.

The full severity-ranked hardening backlog is in `docs/PROD-REFLECTION.md`; a self-adversarial review
with live-state verification is in `REVIEW.md`.
