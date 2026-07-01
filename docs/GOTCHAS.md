# GOTCHAS — issues hit across Phases 0–4 (and how we resolved them)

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

### G7b. Library linking would shift the precomputed manager nonce
- **Symptom:** `forge create ValidatorManager` → "Dynamic linking not supported in create command".
- **Cause:** `ValidatorManager` links the `ValidatorMessages` library; deploying the library first would consume the deployer's nonce 0 and push the ValidatorManager off the precomputed address already committed in the conversion.
- **Resolution:** link the ValidatorManager against the library's *precomputed* nonce-1 address (`forge create --libraries …:ValidatorMessages:<addr>`), deploy ValidatorManager at nonce 0, then deploy the library at nonce 1, then PoAManager at nonce 2. The library only needs to exist before `initializeValidatorSet` is called. Order: VM(0) → ValidatorMessages(1) → PoAManager(2).

### G7c. `invalid opcode: PUSH0` on first L1 deploy (genesis timestamp pre-Durango)
- **Symptom:** deploying any Shanghai-compiled contract fails with `error code -32000: invalid opcode: PUSH0`, even though the network is "post-Durango".
- **Cause:** genesis `timestamp: 0x0` (1970) starts the chain in a **pre-Durango** state, and `eth_estimateGas`/`eth_call` for the first deploy run against the genesis-time ruleset (the chain is still at block 0 because subnet-evm only mints on demand). Pre-Durango, the Shanghai `PUSH0` opcode is invalid. The repo's `warp-genesis-template.json` uses a post-Durango genesis timestamp (`0x667B19F0`) for exactly this reason.
- **Resolution:** set the genesis `timestamp` to a post-Durango value (`0x667B19F0`). Then the chain is Durango-active from block 0 and PUSH0 is valid. (Genesis is immutable → recreate the chain; deployer nonces reset per chain, so the precomputed addresses are unchanged, but the subnet must be recreated since a subnet converts only once.)

### G7d. signature-aggregator can't bootstrap on a single-node network
- **Symptom:** `signature-aggregator` fatals at startup: `failed to connect to any bootstrap nodes`.
- **Cause:** its app-request network connects to primary-network validators discovered via the node's `info.peers` API; on a single-node network `info.peers` is **empty**, so `numConnected` stays 0 (`peers/app_request_network.go`). `manually-tracked-peers` are tracked but not counted toward the bootstrap quorum.
- **Resolution:** run a **2-node** primary network (node1 exists only so node0's `info.peers` is non-empty). Register **only node0** as the L1 validator (track-subnets + convert on node0), so the L1 validator set is still exactly one. Point the aggregator's `info-api`/`p-chain-api` at node0 and add node0 to `manually-tracked-peers` (so the subnet signature request reaches the validator). Config also needs `allow-private-ips: true` for local IPs.

### G7e. admin-control demo reverts: decoding the right error proves authorization
- When showing PoA control, simulating `initiateValidatorRemoval` of the sole validator **through PoAManager** reverts with `MaxChurnRateExceeded(100)` (`0xdfae8801`), *not* an ownership error. That's the proof the admin path is authorized: it passed both ownership gates (deployer→PoAManager→ValidatorManager) and only failed a business rule (removing weight 100 = 100% churn > 20% max). A non-owner / the bare admin EOA calling the ValidatorManager directly reverts with `OwnableUnauthorizedAccount` (`0x118cdaa7`).

### G8. platform-cli against a local network
- **Note:** use `--rpc-url http://127.0.0.1:<port> --key-name ewoq --allow-insecure-http` (localhost is permitted). Network ID auto-detected (88888), address HRP `custom`.

### G9. Version skew (platform-cli ↔ node) — benign so far
- platform-cli is built against avalanchego **v1.14.1**; the node is **v1.14.2**. Subnet/chain creation, L1 conversion, and validator registration all worked, so they are compatible in practice.

### G10. `forge create --constructor-args` swallows later flags
- **Symptom:** `forge create <c> --constructor-args 0 --private-key … --rpc-url …` ignored `--rpc-url` and tried `localhost:8545`.
- **Cause:** `--constructor-args` is variadic; placed before other flags it consumes them as constructor args.
- **Resolution:** put `--constructor-args` **last** on the command line (see `phase1/deploy.sh`).

### G11. `cast` field-access quirks (foundry 1.7.1)
- `cast tx <hash> [field]` and `cast receipt <hash> [field]` take the field **positionally** — there is no `--field` flag.
- `cast block <hash>` has **no** positional field; extract fields with `cast block … --json | jq -r '.field'`.
- `cast receipt <hash> status` returns `true`/`false` (not `0x1`/`0x0`); the `--json` form returns `0x1`. Handle both when scripting (done in `tools/`).

## Key/role isolation decision (P1, pending confirmation)
- Reusing **ewoq** as the L1 deployer is risky for the precompute approach: any stray L1 tx from ewoq shifts its nonce and breaks the committed conversion address. EVM nonces are per-account-per-chain (P-chain ops don't affect them), but tooling/relayer/test txs could. **Leaning to a dedicated deployer key**, funded in genesis and set as Native-Minter admin; ewoq stays the P-chain signer. Mirrors the relayer's "exclusive key" requirement in Phase 2.

## P2 — ICTT gas token (ERC-20 → native)

### G12. `cast call` typed-uint output carries a `[1e..]` scientific annotation
- **Symptom:** `bc` errors (`(standard_in) 1: syntax error`) and string compares break when reading
  large uints, e.g. `totalSupply()(uint256)` returns `10000000000000000000000000000 [1e28]`.
- **Cause:** foundry 1.7.1 appends a human-readable scientific suffix to decoded integers.
- **Resolution:** strip it — take the first whitespace token (`ucall()` in `phase2/_common.sh` =
  `cast call … | awk '{print $1}'`). `cast balance` is **not** affected (bare decimal).

### G13. `initialReserveImbalance` is immutable + operator-supplied; back it conservatively
- **Symptom:** none if done right; getting it wrong silently under/over-collateralizes the bridge,
  and it can't be changed (constructor-only, `NativeTokenRemoteUpgradeable.sol:170`).
- **Cause:** the contract doesn't read native supply; it trusts the number. It must cover the
  pre-bridge native so redemptions stay solvent.
- **Resolution:** set it to the genesis native alloc (**1e26**). Base-fee **burning only reduces**
  circulating native, so 1e26 is an exact upper bound → the home stays fully (≥) collateralised
  ("reserve-sufficient"). Fund all Phase-2 infra (keyless deployer, relayer L1 gas) by **plain
  transfers from the deployer**, never `mintNativeCoin` — direct mints are unbacked
  (`totalNativeAssetSupply = _totalMinted + initialReserveImbalance − burned`).

### G14. Relayer embeds the aggregator → needs quorum on BOTH signing subnets
- **Symptom:** risk of "failed to create signed message" / stalled delivery on a small local net.
- **Cause:** the relayer aggregates Warp signatures itself; C→L1 messages are signed by the
  **primary network**, L1→C by the **L1 subnet**. With equal 50/50 primary stake, connecting to
  only one node = 50% < 67% quorum.
- **Resolution:** `allow-private-ips: true` + `manually-tracked-peers` = **both** primary nodes
  (capture node1's NodeID/staking-IP from its `process.json`). Confirmed at startup:
  `Connected to sufficient stake … numConnectedPeers: 2` (primary) and `: 1` (L1 subnet).

### G15. `forge create` swallows later flags wasn't needed — deploy via `cast --create`
- For complex constructors (structs/strings) we abi-encode args and append to the artifact's
  creation bytecode: `cast send --create "0x${bytecode}${abiArgs#0x}"` (mirrors the repo's
  `deploy_registry.sh`). Avoids `forge create`'s cwd/recompile and the G10 variadic-flag trap.
  Confirmed no linked libraries in ERC20TokenHome/NativeTokenRemote/ExampleERC20 (`linkReferences`
  empty), so plain `--create` is safe.

### G16. P-Chain→L1 ack is verified against the L1 subnet, NOT the primary network
- **Symptom (anticipated):** if leg B aggregates the `L1ValidatorRegistration(registered=true)` ack
  with the **primary network**, `completeValidatorRegistration` would reject it ("cannot retrieve
  validator set" / signature verify fail) even with both nodes signing.
- **Cause:** the subnet-evm warp precompile verifies a warp message whose `SourceChainID ==
  PlatformChainID` (the P-Chain) against the **receiving L1's own subnet** validator set, never the
  primary network — hardcoded at `avalanchego/graft/subnet-evm/precompile/contracts/warp/config.go:234`
  ("the primary network validator set is never required when verifying messages from the P-chain").
  This holds regardless of `requirePrimaryNetworkSigners`.
- **Resolution:** sign the ack with the **L1 subnet** + the RegisterL1Validator-preimage justification
  (matches `icm-contracts tests/utils/validator_manager.go:1488`). `registerl1 -ack-mode subnet` (now
  the default). node0 alone (weight 100 of 120 ≥ 67%) satisfies the L1-subnet quorum, so the ack does
  NOT need both nodes. Corrected an earlier wrong assumption that the ack needed 67% of the primary
  network.

### G17. RegisterL1ValidatorTx rejected on an idle P-Chain — proposerVM PChainHeight lag
- **Symptom:** `platform l1 register-validator` → `failed verifying warp messages: unknown validator:
  NumIndices (0) >= NumFilteredValidators (0)`, even though the sig-aggregator signed the message
  fine (node0, weight 100/100) and `getCurrentValidators`/`getValidatorsAt(latest)` show node0.
- **Cause:** the P-Chain verifies a tx's warp message against the validator set at the *preferred
  block's* proposerVM `PChainHeight` (`platformvm/block/executor/manager.go` → `GetMinimumHeight`),
  NOT the tip. The L1's initial validator (node0) only exists from the conversion height (here P-Chain
  height 3); on a near-idle P-Chain the preferred block was built against an earlier height where the
  L1 set is still empty → `len(vdrs)=0`. (`getValidatorsAt` per height confirmed: empty at 0-2,
  node0 at 3.)
- **Resolution:** advance the P-Chain a few blocks past the conversion height so the preferred block
  references a populated height — issue benign P-Chain txs (`platform subnet create` ×2 took height
  3→5). Then the register tx verifies. The icm-contracts e2e suite does the analogous
  `AdvanceProposerVM`/`PChainProposerVMWorkaround` (issue L1 txs + sleep) for the same reason. Also
  confirmed the ack (leg B) is subnet-signed (G16) and completed without extra advancement.
