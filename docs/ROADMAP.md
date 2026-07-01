# ROADMAP — progress & results

> **All four phases complete & verified** (2026-07-01). Per-phase plans + adversarial reviews +
> as-built results live in `docs/PHASE2.md`/`PHASE3.md`; the end-to-end summary is `WRITEUP.md`;
> the key map is `docs/KEYS.md`; visuals are `docs/DIAGRAMS.md`.

## Decision log
- PoA control model → **PoAManager wrapper** (documented PoA→PoS migration path).
- ValidatorManager deployment → **direct, post-launch, no proxy** (handoff = ownership transfer).
- ICM runtime → **prebuilt binaries in tmux**.
- Genesis precompiles baked now → Native Minter (admin = **deployer EOA** `0x09489ada…`, verified
  live — *not* ewoq) + Warp (quorum 67).
- Local funding / P-Chain signer / C-Chain cash holder → **ewoq** key; L1 deploy/mint → dedicated
  **deployer** key. Full key map: `docs/KEYS.md`.

## Phase 0 — Prerequisites & fixes
- [x] **P0.1** subnet-evm VM plugin built → `~/work/run/plugins/srEXiWaHuhNyGwPUi444Tu47ZEDwxTWrbQiuD7FmgSAQ6X7Dy` (66 MB ELF). Built with `-buildvcs=false` (root-owned repo breaks VCS stamping). VM-ID reconciled with `chain create --vm-id`.
- [x] **P0.2** Contracts compiled offline → `~/work/contracts/` (`forge build` OK; OZ + forge-std vendored under `icm-services/lib/`). ValidatorManager, PoAManager, ExampleERC20 present.
- [ ] **P0.3** Key + RPC plumbing (ewoq confirmed for P-chain + EVM; local RPC URL captured after network start).
- [~] **P0.4** Doc/housekeeping fixes (CLAUDE.md updated; findings recorded in ARCHITECTURE.md).
- [~] **P0.5** Scoped docs created (ARCHITECTURE/REQUIREMENTS/ROADMAP).

## Phase 1 — PoA L1, one validator — ✅ COMPLETE

Reproduce: `phase1/launch.sh` (network→subnet→track→chain→convert) → `phase1/deploy.sh`
(VM+lib+PoAManager) → start signature-aggregator (`run/sigagg-config.json`) → `run/initl1`
(initialize + initializeValidatorSet) → `phase1/verify.sh <validationID>`.

- [x] P1.1 2-node network (node0 = sole L1 validator; node1 = aggregator bootstrap peer — G7d)
- [x] P1.2 L1 genesis (`phase1/genesis.json`): chainId 99001, post-Durango timestamp (G6),
      Native Minter admin + Warp; deployer-funded alloc
- [x] P1.3 Subnet created (platform-cli, ewoq)
- [x] P1.4 node0 tracks subnet (manual `track-subnets` + restart — G5)
- [x] P1.5 L1 chain created; bootstraps + produces blocks after conversion
- [x] P1.6 ValidatorManager(0)+ValidatorMessages(1)+PoAManager(2) deployed at precomputed
      addresses; `initialize(admin=PoAManager)` (G7, G7b)
- [x] P1.7 ConvertSubnetToL1 — single validator on P-chain (manager = precomputed VM addr)
- [x] P1.8 `initializeValidatorSet` via aggregated warp message (`run/initl1`, G7c/G7d)
- [x] P1.9 Verified — see results below
- [x] **GATE:** validated → proceeded to Phase 2

## Phase 2 — C-Chain ERC-20 as L1 native gas token (ICTT) — ✅ COMPLETE

Built on the running Phase-1 L1 (no re-genesis). Reproduce: `phase2/deploy-teleporter.sh` →
`deploy-ictt.sh` → `start-relayer.sh` (tmux) → `register-collateralize.sh` → `verify.sh`.

- [x] P2.A TeleporterMessenger (Nick's keyless method, local fixtures) + TeleporterRegistry on
      **both** C-Chain and L1; `cast code` guard on both.
- [x] P2.B Cash ERC-20 (ExampleERC20, 18-dec, 1e28, ewoq) + ERC20TokenHome on C-Chain;
      NativeTokenRemote on L1; Native-Minter `setEnabled(remote)` (role Enabled).
- [x] P2.C ICM relayer (bidirectional, tmux) — embedded aggregator reached quorum on **both**
      signing subnets (primary network 2/2 peers; L1 subnet 1/1).
- [x] P2.D registerWithHome (relayed L1→C) → `collateralNeeded`=1e26 → ewoq addCollateral → 0.
- [x] P2.E **GATE passed** — fresh payee funded only by bridged cash paid its L1 gas from that
      balance; debit == value+gasUsed·effGasPrice exactly; minted Δ == cash-locked Δ == 5e18.

See `docs/PHASE2.md` → *Results* for addresses + gate output.

### Last successful run (addresses are stable across rebuilds; IDs change per run)
- ValidatorManager `0xe69FCC9F4DAE73a660844F899f73b5948dfCAF95` (owner = PoAManager)
- ValidatorMessages lib `0x0b05FD5fc0DD9b8EFA3722a48d72F1095a16e3A7`
- PoAManager `0x0e9c00e5F33f631D2Ae3E9a71d79b1a5E8782820` (owner = deployer/admin `0x09489ada…`)
- Deployer `0x09489ada24899f74B5d9c37c348a4e5b2a6F4BC1` (dedicated key; Native-Minter admin)

## Test results (Phase 1)
- **(1) L1 live & producing blocks:** block height advances on demand (e.g. 6→7 on a tx).
- **(2) exactly one validator:** P-chain `getCurrentValidators(subnet)` count = 1 (weight 100);
  contract `getValidator` status = 2 (Active), weight 100; `l1TotalWeight` = 100.
- **(3) admin controls the set:** `ValidatorManager.owner` = PoAManager; `PoAManager.owner` =
  admin key. Non-owner / bare admin EOA calling the manager directly → `OwnableUnauthorizedAccount`
  (`0x118cdaa7`). Admin **via PoAManager** passes both ownership gates and only reverts on
  `MaxChurnRateExceeded` (`0xdfae8801`) — proving authorization.

## Operator tooling (`tools/`)
Manual terminal toolkit for operating/observing the chain (bash + cast/curl/jq, auto-sources
`run/env.sh`). Observability: `status, block, tx, receipt, logs, watch, balance, validators`.
State-changing: `send`. Admin: `mint-native` (Native Minter precompile), `validator-admin`
(PoAManager onlyOwner). See `tools/README.md`. Tested against the live Phase-1 L1.

## Phase 3 — ✅ COMPLETE & VERIFIED (2026-07-01)
PoA→PoS handoff + 2nd validator via the staking flow. Deployed `NativeTokenStakingManager`
(`0xc85A…3627`) + `ExampleRewardCalculator(100)`; `transferValidatorManagerOwnership(→StakingManager)`
(irreversible, gated); funded a staker by bridging 110 cash→native; registered **node1** through the
full L1↔P round trip (`initiateValidatorRegistration{100e18}` → subnet-signed RegisterL1Validator →
`platform l1 register-validator` → subnet-signed `L1ValidatorRegistration(registered=true)` →
`completeValidatorRegistration`). **Result:** node1 Active in P-Chain (w20) **and** the
ValidatorManager, via staking not conversion; `l1TotalWeight=120`; handoff proven. Details +
addresses in `docs/PHASE3.md`; scripts in `phase3/`. Key gotchas: G16 (ack signed by L1 subnet, not
primary), G17 (proposerVM PChainHeight lag on the idle P-Chain → advance height before the register tx).
Single-node restart (`phase3/track-node1/`) added node1 to the subnet without bouncing node0.

## Phase 4 — ✅ COMPLETE & VERIFIED (2026-07-01)
Cross-chain settlement, **both directions**, over the Phase-2 ICTT bridge (no new contracts). A fresh
payer (C-Chain) pays a fresh payee (L1) — 10 cash → 10 native (forward) — then the payee pays 4 native
→ 4 cash back to the payer (return; INITIAL>RETURN so the payee can afford it + its own L1 gas). Both
balances proven on both chains before/after; net: payer −6 cash, payee ≈+6 native, home cash-locked
+6, still collateralized. **Repeatable** — `phase4/verify.sh` provisions fresh accounts each run
(verified over 3 consecutive runs); `phase4/settle.sh` is a reusable one-way primitive. The required
direction (C→L1) plus a return leg that also exercises redemption solvency.

## Status: all four phases complete
- **Deliverable:** `~/work/WRITEUP.md` updated through Phase 4 (+ `docs/PROD-REFLECTION.md` for the
  production-hardening analysis).
- **Cleanup:** two throwaway subnets (`PrjQ…`, `LyFv…`) were created to advance the P-Chain height
  (G17) — harmless artifacts on the local P-Chain, no validators/chains attached.
