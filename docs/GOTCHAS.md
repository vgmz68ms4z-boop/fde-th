# GOTCHAS — issues hit in Phases 0–1 (and how we resolved them)

> A running log of non-obvious problems and their fixes, for the writeup and for anyone
> reproducing the build. Each entry: symptom → cause → resolution.

## P0 — Prerequisites

### G1. subnet-evm plugin build fails: `error obtaining VCS status: exit status 128`
- **Symptom:** `go build ./plugin/` in `/opt/fde/repos/avalanchego/graft/subnet-evm` errors; no binary produced (and `set -e` didn't stop the script cleanly — only the missing artifact revealed it).
- **Cause:** the repo is owned by root; git refuses VCS introspection ("dubious ownership"), and Go's default VCS stamping treats that as fatal.
- **Resolution:** build with **`-buildvcs=false`** and `-o` to an owned path (`~/work/run/plugins/<vmID>`). Don't run `scripts/build.sh` directly — its symlink step writes into the root-owned `build/plugins`, which fails. Always verify the output binary exists after building.

### G2. VM-ID mismatch between plugin and chain creation
- **Symptom:** risk that the node can't find the VM for the chain.
- **Cause:** subnet-evm `scripts/build.sh` names the plugin `DEFAULT_VM_ID = srEXiWaHuhNyGwPUi444Tu47ZEDwxTWrbQiuD7FmgSAQ6X7Dy`, while platform-cli `chain create` *defaults* to `constants.SubnetEVMID` (bytes `"subnetevm"`, a different CB58).
- **Resolution:** name the plugin file = the VM ID and pass that **same** id to `chain create --vm-id`. We use `srEXiWaHuhNyGwPU…` consistently. (Confirmed working: the node loaded the VM — the later failure was genesis, not the plugin.)

### G3. Foundry build offline: where is the project root?
- **Symptom:** `icm-contracts/` has no `foundry.toml`/`lib/`.
- **Cause:** the Foundry project is rooted at **`/opt/fde/repos/icm-services`** (`src=icm-contracts/avalanche/`), with OZ + forge-std vendored under `lib/` and remapped in `remappings.txt`.
- **Resolution:** copy `foundry.toml`, `remappings.txt`, `lib/`, `icm-contracts/` into an owned dir (`~/work/contracts/`) and `forge build`. No external fetch needed (satisfies the no-external-sources constraint). Source is root-owned, so copying is required to write `out/`.

## P1 — Launching the PoA L1

### G4. tmpnet HTTP ports are dynamic and change on restart
- **Symptom:** RPC calls 404/refused after a restart.
- **Cause:** tmpnet assigns dynamic ports (`http-port: 0`); the port is reassigned on every restart.
- **Resolution:** after any (re)start, re-read the node URI from `<nodeDir>/process.json` (`.uri`) and refresh `run/env.sh`.

### G5. A platform-cli-created subnet is not auto-tracked by tmpnet
- **Symptom:** node doesn't run the new chain.
- **Cause:** tmpnet only auto-sets `track-subnets` for subnets it creates via its own abstraction. We create the subnet with platform-cli, so tmpnet doesn't know about it.
- **Resolution:** add `"track-subnets": "<subnetID>"` to the node's persisted `config.json` `.flags`, then `tmpnetctl restart-network` (it re-reads `config.json` and regenerates `flags.json`). Verified `track-subnets` lands in the live `flags.json`.

### G6. Genesis rejected: `warp cannot be activated before Durango`
- **Symptom:** `error creating chain … failed to verify genesis: invalid precompile upgrades: warp cannot be activated before Durango`. Chain RPC returns 404.
- **Cause:** `warpConfig.blockTimestamp: 0` (1970) precedes the network's Durango activation. For **custom** networks, avalanchego sets `DurangoTime = InitiallyActiveTime` = 2020-12-05 (`upgrade/upgrade.go`), so any timestamp < that is "before Durango".
- **Resolution:** set `warpConfig.blockTimestamp` to a post-Durango value (we use `1719343601`, the repo template's value). Native-minter config can stay at `0` (no Durango dependency). The failed-genesis chain stays registered on the subnet as a dead chain (harmless); recreate the chain with the fixed genesis.

### G7. Chicken-and-egg: chain won't bootstrap/produce blocks before it has a validator
- **Symptom:** chain stuck `isBootstrapped: false`; RPC returns 503 "chain is not done bootstrapping"; never advances.
- **Cause:** a subnet chain needs a validator to finish bootstrapping and produce blocks. The validator is registered by `ConvertSubnetToL1`. But conversion records the ValidatorManager **address** (hashed into the conversion ID) — and we can't deploy the manager on the L1 before block production exists.
- **Resolution (chosen):** **convert first against a precomputed address.** Precompute the ValidatorManager address = `compute-address(deployer, nonce 0)`, run `ConvertSubnetToL1 --manager <that address>` (registers the node as validator — no contract call yet), let the chain start producing blocks, then deploy ValidatorManager (nonce 0) + PoAManager (nonce 1) and call `initializeValidatorSet`. Only the **ValidatorManager** address needs precomputing (PoAManager is just the owner, deployed after and referenced via `initialize`). The ValidatorManager constructor takes `ICMInitializable`; pass **`Allowed` (0)** to deploy the implementation directly and `initialize()` it with **no proxy** (it only `_disableInitializers()` when passed `Disallowed`).

### G8. platform-cli against a local network
- **Note:** use `--rpc-url http://127.0.0.1:<port> --key-name ewoq --allow-insecure-http` (localhost is permitted). Network ID auto-detected (88888), address HRP `custom`.

### G9. Version skew (platform-cli ↔ node) — benign so far
- platform-cli is built against avalanchego **v1.14.1**; the node is **v1.14.2**. Subnet/chain creation P-chain txs worked, so they are compatible in practice. Watch this at conversion/validator-registration time.

## Key/role isolation decision (P1, pending confirmation)
- Reusing **ewoq** as the L1 deployer is risky for the precompute approach: any stray L1 tx from ewoq shifts its nonce and breaks the committed conversion address. EVM nonces are per-account-per-chain (P-chain ops don't affect them), but tooling/relayer/test txs could. **Leaning to a dedicated deployer key**, funded in genesis and set as Native-Minter admin; ewoq stays the P-chain signer. Mirrors the relayer's "exclusive key" requirement in Phase 2.
