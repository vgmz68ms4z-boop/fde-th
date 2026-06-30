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
- [ ] P1.1 Local network up (tmux); node URI / NodeID / BLS PoP captured
- [ ] P1.2 L1 genesis authored
- [ ] P1.3 Subnet created (platform-cli)
- [ ] P1.4 Node tracks subnet
- [ ] P1.5 L1 chain created; blocks producing
- [ ] P1.6 ValidatorManager + PoAManager deployed & initialized
- [ ] P1.7 ConvertSubnetToL1 — single validator registered on P-chain
- [ ] P1.8 initializeValidatorSet on-chain (warp message via signature-aggregator)
- [ ] P1.9 Verification: blocks + one validator (P-chain & contract) + admin control demo
- [ ] **GATE:** validate before Phase 2

## Phases 2–4 — parked (pending validation gate)
- Phase 2: C-Chain ERC-20 → L1 native gas via ICTT (ERC20TokenHome ↔ NativeTokenRemote + relayer).
- Phase 3: PoA→PoS handoff (NativeTokenStakingManager; transfer ValidatorManager ownership) + staked 2nd validator.
- Phase 4: cross-chain settlement demo.

## Test results
_(record command outputs / block heights / validator queries here as Phase 1 executes)_
