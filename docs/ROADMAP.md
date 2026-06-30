# ROADMAP — progress & results

> Active scope: **Phase 0 + Phase 1**. Phases 2–4 are parked behind the post-Phase-1 validation
> gate. Update with outcomes/test results as each step completes.

## Decision log
- PoA control model → **PoAManager wrapper** (documented PoA→PoS migration path).
- ValidatorManager deployment → **direct, post-launch, no proxy** (handoff = ownership transfer).
- ICM runtime → **prebuilt binaries in tmux**.
- Genesis precompiles baked now → Native Minter (admin = ewoq EOA) + Warp (quorum 67).
- Local funding → **ewoq** key.

## Phase 0 — Prerequisites & fixes
- [x] **P0.1** subnet-evm VM plugin built → `~/work/run/plugins/srEXiWaHuhNyGwPUi444Tu47ZEDwxTWrbQiuD7FmgSAQ6X7Dy` (66 MB ELF). Built with `-buildvcs=false` (root-owned repo breaks VCS stamping). VM-ID reconciled with `chain create --vm-id`.
- [x] **P0.2** Contracts compiled offline → `~/work/contracts/` (`forge build` OK; OZ + forge-std vendored under `icm-services/lib/`). ValidatorManager, PoAManager, ExampleERC20 present.
- [ ] **P0.3** Key + RPC plumbing (ewoq confirmed for P-chain + EVM; local RPC URL captured after network start).
- [~] **P0.4** Doc/housekeeping fixes (CLAUDE.md updated; findings recorded in ARCHITECTURE.md).
- [~] **P0.5** Scoped docs created (ARCHITECTURE/REQUIREMENTS/ROADMAP).

## Phase 1 — PoA L1, one validator
- [x] P1.1 Local network up; node `NodeID-A56fBtJDemCe9Sqi2HjXyjpFgZACPT2at`; BLS PoP captured
- [x] P1.2 L1 genesis authored (`phase1/genesis.json`; warp blockTimestamp fixed — see [GOTCHAS](GOTCHAS.md) G6)
- [x] P1.3 Subnet created → `sKdSqRgiH6ZsQjCTMHaC3NGyDVgf3EBZHd7QexB27E3kj1iVx`
- [x] P1.4 Node tracks subnet (manual `track-subnets` + restart — G5)
- [~] P1.5 L1 chain created → `2VWSj2M6EYpwDc1r6xCSWQEmkbovpdhMiSue1SmvZNp3jLxyzP`; genesis valid, **bootstrapping (no blocks yet)** — blocked on validator (G7). Dead chain `Kq9yhk…` from the bad-genesis attempt lingers on the subnet.
- [ ] P1.6 Deploy ValidatorManager + PoAManager & initialize (convert-first / precompute approach — G7)
- [ ] P1.7 ConvertSubnetToL1 — single validator registered on P-chain
- [ ] P1.8 initializeValidatorSet on-chain (warp message via signature-aggregator)
- [ ] P1.9 Verification: blocks + one validator (P-chain & contract) + admin control demo
- [ ] **GATE:** validate before Phase 2

### Open decisions before resuming chain actions
- **Dedicated deployer key** (leaning yes): fund in genesis + set as Native-Minter admin; ewoq stays P-chain signer. Requires regenerating genesis + a clean chain. See [GOTCHAS](GOTCHAS.md) "Key/role isolation".
- Whether to tear down and rebuild the network/subnet/chain cleanly (recommended, given the dead chain + genesis change) vs. add another chain to the existing subnet.

## Phases 2–4 — parked (pending validation gate)
- Phase 2: C-Chain ERC-20 → L1 native gas via ICTT (ERC20TokenHome ↔ NativeTokenRemote + relayer).
- Phase 3: PoA→PoS handoff (NativeTokenStakingManager; transfer ValidatorManager ownership) + staked 2nd validator.
- Phase 4: cross-chain settlement demo.

## Test results
_(record command outputs / block heights / validator queries here as Phase 1 executes)_
