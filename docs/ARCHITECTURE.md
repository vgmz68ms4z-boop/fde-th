# ARCHITECTURE — verified component map & decisions

> Scope: the **component/version map and cross-phase design decisions**. Per-phase as-built results
> live in `docs/PHASE2.md`/`PHASE3.md`; the end-to-end summary is `WRITEUP.md`; keys are in
> `docs/KEYS.md`; visuals in `docs/DIAGRAMS.md`. **All four phases are complete** (see *Build/run
> status* below). All facts verified against the pinned source in `/opt/fde/repos`, not from memory.

## Pinned versions (verified)
| Component | Version | Path / note |
|---|---|---|
| avalanchego (node, tmpnetctl) | **1.14.2** | `/opt/fde/repos/avalanchego/build/{avalanchego,tmpnetctl}` (`version/constants.go`) |
| subnet-evm + coreth (grafted) | **v1.14.2** | `/opt/fde/repos/avalanchego/graft/subnet-evm` |
| platform-cli | builds vs avalanchego **v1.14.1** | `/opt/fde/repos/platform-cli/platform` — minor skew vs node 1.14.2; verify first P-chain tx |
| icm-services relayer | **v1.7.5** (prebuilt) | `/opt/fde/repos/icm-services/build/icm-relayer` |
| icm-services sig-aggregator | prebuilt | `/opt/fde/repos/icm-services/build/signature-aggregator` |
| icm-contracts (Solidity) | pragma **0.8.30**, OZ **5.0.2** | `/opt/fde/repos/icm-services/icm-contracts/avalanche`; Foundry root `/opt/fde/repos/icm-services` |

## Validator-manager contracts (the Phase-1 pieces)
Source: `/opt/fde/repos/icm-services/icm-contracts/avalanche/validator-manager/`

- **`ValidatorManager.sol`** — the single core. `Initializable + OwnableUpgradeable + ACP99Manager`.
  `initialize(ValidatorManagerSettings{admin, subnetID, churnPeriodSeconds, maximumChurnPercentage})`
  → `__Ownable_init(settings.admin)`. All set mutations (`initiateValidatorRegistration/Removal/
  WeightUpdate`) are `onlyOwner`. `initializeValidatorSet(ConversionData, msgIndex)` ingests the
  P-chain `SubnetToL1Conversion` warp message. `complete*` calls are permissionless.
  **Control of the validator set == ownership of this contract.**
- **`PoAManager.sol`** — thin `Ownable` wrapper holding an immutable `ValidatorManager` ref.
  `constructor(address owner, IValidatorManagerExternalOwnable validatorManager)`. Owner (admin
  EOA) drives the `initiate*` calls; **`transferValidatorManagerOwnership(newOwner)`** hands the
  underlying manager to a future StakingManager (Phase 3).
- Forward-pointers (Phase 3+): `StakingManager.sol` (abstract) + `NativeTokenStakingManager.sol`
  (stake = `msg.value`, rewards minted via Native Minter precompile `0x02..01`).

## Decisions (confirmed)
1. **PoA control = PoAManager wrapper.** Admin EOA → owns `PoAManager` → owns `ValidatorManager`.
   Phase-1 "admin key controls the set" is satisfied; Phase-3 handoff is one
   `transferValidatorManagerOwnership(stakingManager)` call (the repo's documented migration path,
   `PoAMigration.md`). Tradeoff: one extra contract vs direct EOA ownership.
2. **ValidatorManager deployed directly, post-launch (no proxy).** The PoA→PoS handoff is an
   *ownership transfer*, not a contract upgrade, so a proxy is unnecessary. Verified: the
   `ValidatorManager` constructor takes `ICMInitializable` and only calls `_disableInitializers()`
   when passed `Disallowed` — so passing **`Allowed` (0)** lets us `initialize()` the
   directly-deployed implementation with no proxy. Tradeoff: not upgradeable — acceptable here.
   - **Convert-first / precompute (resolves a bootstrap deadlock):** an L1 chain won't produce
     blocks until it has a validator (registered by `ConvertSubnetToL1`), but conversion commits
     the ValidatorManager **address** into the conversion ID. So we **precompute** the
     ValidatorManager address = `compute-address(deployer, nonce 0)`, convert against it, let
     blocks start, then deploy ValidatorManager (nonce 0) + PoAManager (nonce 1) and
     `initializeValidatorSet`. Only the ValidatorManager address is committed — the PoAManager is
     just the owner, deployed after and wired via `initialize`. See [GOTCHAS](GOTCHAS.md) G7.
3. **Dedicated L1 deployer key (confirmed, adopted).** Use a fresh key (not ewoq) for L1 EVM
   deploys so contract addresses are deterministic (nonce 0) and isolated from the P-chain signer
   and the Phase-2 relayer key. Funded in genesis and set as the Native-Minter admin. EVM nonces
   are per-account-per-chain (P-chain ops don't affect them); the risk reusing ewoq is a stray L1
   tx shifting the nonce and breaking the committed conversion address. Full key map: `docs/KEYS.md`.
4. **Relayer + signature-aggregator run as the prebuilt binaries in tmux** (per the working
   agreement's tmux rule), not docker.
5. **Native Minter + Warp precompiles are baked into L1 genesis now** (genesis is immutable).
   `contractNativeMinterConfig.adminAddresses = [deployer EOA]` (verified live: `= 0x09489ada…`);
   the NativeTokenRemote / StakingManager get *enabled* minter rights at runtime in Phases 2/3.
   `warpConfig.quorumNumerator = 67`.
6. **Local network funding via the well-known `ewoq` key** (built into tmpnet and platform-cli;
   P-chain `--key-name ewoq`, EVM addr `0x8db97C7cEcE249c2b98bDC0226Cc4C2A57BF52FC`). No faucet.

## Findings worth recording
- **VM-ID reconciliation:** subnet-evm `scripts/build.sh` installs the plugin under
  `DEFAULT_VM_ID = srEXiWaHuhNyGwPUi444Tu47ZEDwxTWrbQiuD7FmgSAQ6X7Dy`, while platform-cli
  `chain create` *defaults* to `constants.SubnetEVMID` (the bytes `"subnetevm"`, a different CB58).
  We make them agree by naming the plugin file = the VM ID and passing the **same** `--vm-id` at
  chain creation. Our plugin is built at `~/work/run/plugins/<that id>`.
- **Plugin build:** go VCS stamping fails on the root-owned repo (`error obtaining VCS status:
  exit status 128`); build with **`-buildvcs=false`** and `-o` to an owned path.
- **Stale doc:** `PoAMigration.md` calls the handoff function
  `transferUnderlyingValidatorManagerOwnership`; the real contract function is
  **`transferValidatorManagerOwnership`**.

## ICTT (Phase 2) — C-Chain ERC-20 → L1 native gas
Source: `/opt/fde/repos/icm-services/icm-contracts/avalanche/`.
- **`ERC20TokenHome`** (C-Chain) locks cash and tracks per-remote collateral; **`NativeTokenRemote`**
  (L1) mints native via the Native Minter precompile (`0x02..01`) on incoming transfers and is
  granted minter rights at runtime (`setEnabled`). **`TeleporterMessenger`** (fixed universal
  address, Nick's keyless method) + **`TeleporterRegistry`** on each chain carry ICM messages; the
  **ICM relayer** delivers + self-aggregates Warp signatures.
- **Decisions:** cash = 18 decimals ⇒ identity scaling (`tokenMultiplier=1`); `initialReserve
  Imbalance` = genesis native (1e26), fully collateralised, infra funded by transfer not mint
  (reserve-sufficient — [GOTCHAS](GOTCHAS.md) G13); ewoq = C-Chain operator/cash holder (deployer
  has no C-Chain funds); dedicated relayer key, both primary nodes tracked (G14). Built on the
  running Phase-1 L1 — **no re-genesis**. Full rationale + addresses: `docs/PHASE2.md`.

## Build/run status
- **Phase 0:** subnet-evm VM plugin **built** → `run/plugins/<vmID>` (66 MB ELF); contracts
  **compiled** offline (OZ + forge-std vendored under `icm-services/lib/`) → `contracts/out/`.
- **Phase 1: COMPLETE** — PoA L1, one validator (see `ROADMAP.md` for results). Reproduced by
  `phase1/{launch,deploy,verify}.sh` + `run/initl1`. Topology note: 2-node primary network, **one
  L1 validator** (node1 only enables signature-aggregator bootstrap — `GOTCHAS.md` G7d).
- **Phase 2: COMPLETE** — C-Chain cash ERC-20 bridged (ICTT) to be the L1's native gas token;
  gate proven (`phase2/verify.sh`). Detail: `docs/PHASE2.md`.
- **Phase 3: COMPLETE** — PoA→PoS ownership handoff to the StakingManager + a 2nd validator (node1)
  staked through the full P-Chain round trip; gate proven (`phase3/verify.sh`). Detail: `docs/PHASE3.md`.
- **Phase 4: COMPLETE** — cross-chain settlement both ways over the same rails; gate proven and
  repeatable (`phase4/verify.sh`).
- Live-state verification of all gates and the key map: `WRITEUP.md`, `docs/KEYS.md`, `REVIEW.md`.
- **Operator tooling:** `tools/` (observability + admin) — see `tools/README.md`.
- **`initl1` tool** (`phase1/initl1/`): builds the `SubnetToL1Conversion` Warp message, gets it
  signed by the aggregator, and delivers `initializeValidatorSet` via the Warp tx predicate.
