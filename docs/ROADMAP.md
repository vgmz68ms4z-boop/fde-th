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
- [ ] **GATE:** awaiting validation before Phase 2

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

## Next steps
- **Deliverable:** flesh out `~/work/WRITEUP.md` (drafted for Phase 0/1) as later phases land.
- **validator-admin completion flow:** scripts cover the L1-side `initiate*`; add the P-chain
  round trip (`RegisterL1ValidatorTx`/`SetL1ValidatorWeightTx` + `complete*`) — this is the
  Phase-3 staking machinery, reusable for PoA ops.
- **Robustness:** `phase1/launch.sh` hardcodes the precomputed deployer-nonce addresses; if the
  deployer key changes, recompute them. Consider deriving them in-script.
- **Phase 2:** C-Chain ERC-20 → L1 native gas via ICTT (ERC20TokenHome ↔ NativeTokenRemote +
  relayer); grant the NativeTokenRemote Native-Minter `enabled` rights at runtime.
- **Phase 3:** PoA→PoS handoff (deploy NativeTokenStakingManager; `transferValidatorManager
  Ownership` → StakingManager) + register a staked 2nd validator through the full round trip.
- **Phase 4:** cross-chain settlement demo (payer C-Chain → payee L1 native balance).
