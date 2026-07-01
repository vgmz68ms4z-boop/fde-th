# Tokenized-Cash L1 — a PoA→PoS Avalanche L1 whose gas *and* stake token is a C-Chain ERC-20

> **One ERC-20, three jobs.** A single "tokenized cash" token deployed on the Avalanche C-Chain
> becomes (1) the **gas** token of a custom L1, (2) the **staking** token that secures that L1's
> validators, and (3) a **settlement** instrument moved across chains. This repo builds that end to
> end on a local Avalanche network, in four phases, and demonstrates a cross-chain payment on it.

**Status: all four phases complete and verified against the live running network (2026-07-01).**
New here? Read [`WRITEUP.md`](WRITEUP.md) first (the 2-page tour), then come back to this map.

---

## The core idea in 60 seconds

A normal L1 has its own native coin for gas and staking. Here we don't want a new coin — we want an
**existing C-Chain ERC-20** ("cash") to *be* that native coin. Two problems to solve:

1. **Gas:** an L1's native coin is minted by a genesis-trusted **Native Minter** precompile. So we
   bridge the ERC-20 across using an **Interchain Token Transfer (ICTT)**: a *home* contract on the
   C-Chain **locks** cash, a *remote* contract on the L1 **mints** matching native through the
   minter. Lock 1 cash → mint 1 native. Now every L1 transaction pays gas in bridged cash.
2. **Stake:** the L1 starts as **Proof-of-Authority** (an admin key controls the validator set), then
   we hand control to a **StakingManager** whose stake *is* that same bridged native — **Proof-of-
   Stake**. A second validator joins by staking bridged cash. (Gas must exist before stake, which is
   why bridging comes before the PoS conversion.)

A cross-chain settlement then falls out naturally: pay cash on the C-Chain, it arrives as spendable
native on the L1.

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
  home <==>|"ICTT: lock ⇄ mint  (relayer + sig-aggregator)"| remote
  vm <-->|"Warp: convert / register / ack"| P["P-Chain"]
```

Full visuals (topology, deployed resources, the PoA→PoS migration sequence):
[`docs/DIAGRAMS.md`](docs/DIAGRAMS.md).

---

## The four phases

| Phase | What it does | Done when | Verify |
|---|---|---|---|
| **1 — PoA L1** | Launch a subnet, convert it to an L1, run it under Proof-of-Authority with one validator controlled by an admin key. | L1 produces blocks with exactly one validator; the admin key controls the set. | `bash phase1/verify.sh <validationID>` |
| **2 — Gas token** | Deploy the cash ERC-20 on the C-Chain; bridge it (ICTT) so it *is* the L1's native gas asset. | An L1 tx demonstrably pays its gas from a bridged balance. | `bash phase2/verify.sh` |
| **3 — PoA→PoS** | Hand validator-set control from the admin key to a StakingManager (stake = the native token); stake a 2nd validator through the full P-Chain round trip. | The 2nd validator is Active in both P-Chain state and the L1 manager, and it got there via staking — not the conversion tx. | `bash phase3/verify.sh` |
| **4 — Settlement** | A payer on the C-Chain pays a different account on the L1: cash leaves the payer, arrives as spendable native for the payee. | Balances on both chains prove the payment, end to end. | `bash phase4/verify.sh` |

Each phase builds on the previous one on the *same* running chain. Deep dives:
[`docs/PHASE2.md`](docs/PHASE2.md), [`docs/PHASE3.md`](docs/PHASE3.md); the exact requirements +
"done-when" per phase: [`docs/REQUIREMENTS.md`](docs/REQUIREMENTS.md).

---

## Documentation map — where to read what

| Read this… | …when you want |
|---|---|
| [`WRITEUP.md`](WRITEUP.md) | The 2-page tour: what was built, key decisions, what works, the runbook, next steps. **Start here.** |
| [`docs/DIAGRAMS.md`](docs/DIAGRAMS.md) | Pictures: system topology, deployed resources & control chains, the Phase-3 migration sequence. |
| [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md) | The component/version map and the design decisions (with the *why*). |
| [`docs/KEYS.md`](docs/KEYS.md) | Which key is used where and why — the 4 accounts + node BLS keys, and how they're isolated. |
| [`docs/REQUIREMENTS.md`](docs/REQUIREMENTS.md) | Per-phase requirements and pass/fail gates, as a checklist. |
| [`docs/ROADMAP.md`](docs/ROADMAP.md) | Progress log and as-built results (addresses, measured values). |
| [`docs/GOTCHAS.md`](docs/GOTCHAS.md) | The non-obvious problems hit and how they were fixed (symptom → cause → fix). The most useful debugging read. |
| [`docs/PROD-REFLECTION.md`](docs/PROD-REFLECTION.md) | Every demo shortcut and what would change for production, severity-ranked. |
| [`REVIEW.md`](REVIEW.md) | An adversarial self-review scoring the build against the brief, with live evidence. |
| [`docs/NOTES.md`](docs/NOTES.md) | Frozen snapshot of the original brief's key facts (do not edit). |

---

## Repo layout

```
├── WRITEUP.md              # the submission writeup — start here
├── README.md               # this file
├── REVIEW.md               # adversarial self-review + score
├── CLAUDE.md               # working agreement / house rules
├── docs/                   # architecture, diagrams, keys, per-phase detail, gotchas
├── phase1/                 # PoA L1: launch.sh, deploy.sh, genesis.json, verify.sh, initl1/ (Go)
├── phase2/                 # ICTT gas token: deploy-*, start-relayer, bridge, verify.sh
├── phase3/                 # PoA→PoS: deploy-staking, handoff, fund-staker, register-validator,
│                           #          verify.sh, registerl1/ (Go Warp round trip), track-node1/
├── phase4/                 # settlement: settle.sh, verify.sh
├── tools/                  # observability + admin helpers (status, validators, balance, watch, …)
└── contracts/              # Foundry project (foundry.toml, remappings); OZ + icm-contracts vendored
```

Not tracked (build artifacts / pinned-repo copies, see `.gitignore`): `run/` (live network state,
generated env, compiled Go tools) and `icm-services/` (the working copy of the pinned relayer +
contracts repo the Go tools are built against).

---

## Running & reproducing

The network is left **running and inspectable** on the instance. The relayer and signature-aggregator
live in `tmux` sessions (`relayer`, `sigagg`); the two Avalanche nodes run under `run/networks/`.

- **See the current state:** `bash tools/status.sh`, `bash tools/validators.sh`,
  `bash tools/watch.sh blocks`.
- **Reproduce from scratch (all four phases):** the minimal command sequence is the **Runbook** in
  [`WRITEUP.md`](WRITEUP.md#runbook-minimal-reproduction) — each phase builds on the running previous
  one. `run/env.sh` (regenerated by `phase1/launch.sh`) holds every ID and address.
- **Run the demonstration:** `bash phase4/verify.sh` provisions a fresh payer/payee and settles a
  payment both ways, printing both-chain balances before/after.

> Note: `tmpnet` assigns **dynamic ports**, so RPC URLs change per launch — always `source run/env.sh`
> rather than hard-coding a URL.

---

## Key concepts (a quick glossary)

- **C-Chain / P-Chain / L1** — Avalanche's built-in Contract chain (EVM, where the ERC-20 lives), the
  Platform chain (registers subnets/validators), and our custom **L1** (an EVM subnet, chainId 99001).
- **Subnet → L1 conversion** — `ConvertSubnetToL1` registers the first validator on the P-Chain and
  records the address of the contract that will manage the validator set.
- **Native Minter precompile** — a genesis-trusted contract that can mint the L1's native coin. Only
  addresses it's told to trust (here, the ICTT remote) can mint.
- **ICTT (Interchain Token Transfer)** — the home/remote contract pair that bridges a token: *lock on
  the source, mint on the destination* (and the reverse: burn to unlock).
- **Warp + signature-aggregator + relayer** — Avalanche Warp Messaging is how chains prove messages to
  each other via BLS signatures. The **signature-aggregator** collects validator signatures into a
  quorum; the **relayer** delivers the signed message to the destination chain.
- **ValidatorManager / PoAManager / StakingManager** — the on-L1 contracts that own the validator set.
  Under PoA an admin key owns it through the `PoAManager`; the PoA→PoS handoff transfers that ownership
  to a `StakingManager` that admits validators by stake.
- **Churn cap** — a safety rail limiting how much validator weight can change per operation (20% here),
  which is why the second validator enters at weight 20 rather than at parity with the first.

Who signs and pays for what is spelled out in [`docs/KEYS.md`](docs/KEYS.md).

---

## For a reviewer, in order

1. [`WRITEUP.md`](WRITEUP.md) — the tour and the runbook.
2. [`docs/DIAGRAMS.md`](docs/DIAGRAMS.md) — the mental model in three pictures.
3. `bash phase4/verify.sh` — watch a settlement happen on the live network.
4. [`docs/GOTCHAS.md`](docs/GOTCHAS.md) + [`docs/PROD-REFLECTION.md`](docs/PROD-REFLECTION.md) — how
   the hard parts were solved and what would harden for production.
5. [`REVIEW.md`](REVIEW.md) — an honest scorecard of the build against the brief.
