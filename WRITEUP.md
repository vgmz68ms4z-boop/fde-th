# WRITEUP — PoA L1 with a C-Chain ERC-20 as the future gas/stake token

> Status: **Phases 0–2 complete** (PoA L1 + C-Chain ERC-20 as the L1 native gas token via ICTT).
> Phases 3–4 (PoA→PoS, cross-chain settlement) next — this writeup grows as they land. Detail in
> `docs/` (`ARCHITECTURE.md`, `ROADMAP.md`, `GOTCHAS.md`, `REQUIREMENTS.md`, and `PHASE2.md` for
> the full Phase-2 plan + adversarial review + results); scripts in `phase1/` + `phase2/`;
> operator tooling in `tools/`.

## What was built
A local Avalanche network (avalanchego `tmpnet`) with a **subnet-EVM L1** (chainId 99001) running
under **Proof-of-Authority**: a single validator whose membership is controlled by an admin key
through the validator-manager contracts. The L1's genesis already bakes in the precompiles the
later phases need (Native Minter + Warp), so the same chain can become the home of the bridged
ERC-20 gas token without re-genesis.

### How the components fit
- **Network:** a 2-node primary network via `tmpnetctl`. **node0** is the sole **L1 validator**;
  **node1** exists only so the signature-aggregator can bootstrap (its app-request network needs a
  reachable primary peer, which a single-node network can't provide). The L1 validator set is
  therefore still exactly one.
- **VM plugin:** subnet-evm built from the pinned `graft/subnet-evm` source and installed under the
  VM ID used at chain creation.
- **Validator manager (on the L1):**
  - `ValidatorManager` — the core contract; the validator set is gated by its **owner**.
  - `PoAManager` — thin `Ownable` wrapper that *owns* the ValidatorManager. The **admin key owns
    the PoAManager**, so the control chain is `admin key → PoAManager → ValidatorManager`.
  - Deployed directly (no proxy): the PoA→PoS handoff is an *ownership transfer*, not an upgrade.
- **P-chain ↔ L1 link:** `ConvertSubnetToL1` registers node0 as the L1 validator and records the
  ValidatorManager address; `initializeValidatorSet` ingests the P-chain `SubnetToL1Conversion`
  Warp message (aggregated by the signature-aggregator, delivered via the Warp tx predicate) to
  load that set into the contract.

### Phase 2 — the ERC-20 becomes the native gas token (ICTT)
The C-Chain "tokenized cash" ERC-20 is bridged to the L1 so that it *is* the native gas asset:
- **Teleporter base layer:** `TeleporterMessenger` (deployed at its fixed universal address via
  Nick's keyless method, from local pinned fixtures — no external downloads) + a `TeleporterRegistry`
  on **both** the C-Chain and the L1.
- **ICTT pair:** `ERC20TokenHome` on the C-Chain *locks* cash; `NativeTokenRemote` on the L1 *mints*
  matching native through the **Native Minter precompile** (the remote is granted minter rights at
  runtime via `setEnabled` — the deployer is the genesis minter admin). 18-dec cash ⇒ 1 cash = 1
  native, no scaling.
- **ICM relayer** (prebuilt binary, tmux): carries messages both ways and self-aggregates Warp
  signatures. The register handshake (L1→C) and token transfers (C→L1) both flow through it.
- **Handshake:** the remote `registerWithHome` (relayed L1→C) → the home computes
  `collateralNeeded` (= 1e26, the genesis native it must back) → ewoq locks that much cash via
  `addCollateral` → sends are unblocked. From then on every bridge-minted native is backed 1:1 by
  cash locked in the home.

## Key decisions & tradeoffs
- **PoAManager wrapper** (vs. admin EOA owning the manager directly): it's the repo's documented
  PoA→PoS migration path, so Phase 3 is a single `transferValidatorManagerOwnership` call. Costs
  one extra contract.
- **Deploy the manager post-launch against a *precomputed* address** (vs. predeploying it in
  genesis): an L1 chain won't produce blocks until it has a validator, but conversion must commit
  the manager's address up front. We precompute `address = f(deployer, nonce 0)`, convert against
  it, then deploy to exactly that address. Clean and no genesis bytecode surgery — but it couples
  the deploy to a fixed nonce order (the `ValidatorMessages` library is linked at its precomputed
  nonce-1 address so the manager can still land at nonce 0). See `docs/GOTCHAS.md` G7/G7b.
- **Dedicated deployer key** (not the well-known `ewoq`): keeps the L1 contract addresses
  deterministic and isolated from the P-chain signer and the future relayer key. It's funded in
  genesis and set as the **Native Minter admin** (the account that will grant minter rights to the
  ICTT remote in Phase 2). `ewoq` remains the P-chain signer.
- **Genesis baked for later phases:** Native Minter (`adminAddresses=[deployer]`) and Warp
  (`quorumNumerator 67`) are enabled at genesis (immutable), with a post-Durango genesis timestamp
  (a `0` timestamp leaves the chain pre-Durango, where the Shanghai `PUSH0` opcode is rejected —
  G7c).
- **Phase 2 built on the running L1 — no re-genesis** (a subnet converts only once; the remote gets
  minter rights at runtime, so genesis is untouched). The adversarial-review idea of shrinking the
  genesis native alloc was *rejected* for this reason; instead the cash supply (1e28) is sized to
  back all three roles, locking 1e26 as collateral.
- **`initialReserveImbalance` = genesis native (1e26), funded by transfers not mints.** The bridge
  has no awareness of native minted outside it, so all infra (keyless deployer, relayer gas) is
  funded by plain transfers from the deployer's balance — keeping the bridge **reserve-exact**.
  Base-fee burning only *reduces* circulating native, so 1e26 is a safe upper bound. (Phase 3
  staking rewards will mint native by design — a deliberate separate issuance the bridge doesn't
  track.)
- **`ewoq` is the C-Chain operator/cash holder** (the dedicated deployer has no C-Chain balance);
  a **dedicated relayer key** signs deliveries, with **both** primary nodes tracked so the embedded
  aggregator reaches quorum on both signing subnets. See `docs/GOTCHAS.md` G12–G15.

## What works / what doesn't
**Works (verified — `phase1/verify.sh`):** L1 produces blocks; **exactly one validator** in both
P-chain state (`getCurrentValidators` = 1, weight 100) and the contract (`getValidator` Active,
`l1TotalWeight` 100); **admin controls the set** — a non-owner or the bare admin EOA calling the
manager directly reverts `OwnableUnauthorizedAccount`, while the admin **via PoAManager** passes
both ownership gates (only a churn business-rule stops the no-op).

**Works (verified — `phase2/verify.sh`):** the gas-token gate. A fresh L1 account (0 native) is
funded *only* by bridging 5 cash C→L1 (the relayer mints 5 native), then sends an L1 tx and is
debited exactly `value + gasUsed·effectiveGasPrice` — proving gas was paid from the bridged
balance. Cross-checks: remote `getTotalMinted` Δ == cash locked in the home Δ == 5e18;
`getIsCollateralized() == true`. The relayer connected to ≥67% stake on both signing subnets.

**Not yet:** Phases 3–4. Also, `tools/validator-admin.sh` performs only the L1-side `initiate*`
of validator ops; completing them needs the P-chain round trip (Phase-3 machinery).

## Runbook (reproduce Phase 1)
Prereqs (Phase 0, one-time): subnet-evm plugin built into `run/plugins/<vmID>`; contracts compiled
(`forge build` in `contracts/`); `run/deployer.hex` present. Then:
```bash
cd ~/work
bash phase1/launch.sh          # network → subnet → track → chain → ConvertSubnetToL1
bash phase1/deploy.sh          # ValidatorManager(0) + ValidatorMessages(1) + PoAManager(2)
# signature aggregator (tmux):
tmux new -d -s sigagg "/opt/fde/repos/icm-services/build/signature-aggregator --config-file run/sigagg-config.json"
source run/env.sh
run/initl1 -l1-rpc "$L1_RPC" -evm-chain-id 99001 -key "$DEPLOYER_PK" \
  -vm "$VM_ADDR" -admin "$POA_ADDR" -subnet-id "$SUBNET_ID" -blockchain-id "$BLOCKCHAIN_ID" \
  -network-id 88888 -node-id "$NODE_ID" -bls-pub "$BLS_PK" -weight 100 \
  -agg-url http://127.0.0.1:8090/aggregate-signatures
# verify (validationID from: tools/validators.sh):
VID=$(curl -s -X POST --data "{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"platform.getCurrentValidators\",\"params\":{\"subnetID\":\"$SUBNET_ID\"}}" -H 'content-type:application/json' "$NODE_URI/ext/bc/P" | jq -r '.result.validators[0].validationID')
bash phase1/verify.sh "$VID"
```
Operate/inspect with `tools/` (e.g. `tools/status.sh`, `tools/validators.sh`, `tools/watch.sh blocks`).
Note: tmpnet ports are dynamic; `run/env.sh` is regenerated by `launch.sh`.

## Runbook (reproduce Phase 2 — on the running Phase-1 L1)
```bash
cd ~/work
bash phase2/deploy-teleporter.sh      # TeleporterMessenger + Registry on C-Chain + L1
bash phase2/deploy-ictt.sh            # ExampleERC20 + ERC20TokenHome (C) ; NativeTokenRemote + setEnabled (L1)
bash phase2/start-relayer.sh          # dedicated key, fund, write config, launch relayer in tmux
bash phase2/register-collateralize.sh # registerWithHome -> addCollateral (collateralNeeded -> 0)
bash phase2/verify.sh                 # GATE: fresh payee funded by bridge pays its L1 gas
# bridge cash -> native to any L1 address, reusable in phases 3/4:
bash phase2/bridge.sh <recipient> <amountWei>
```
Addresses land in `run/env.sh`; the relayer runs in tmux session `relayer` (log `run/relayer.log`).

## Next steps
- **Phase 3 (PoA→PoS):** deploy `NativeTokenStakingManager`, hand the validator set over with a
  single `transferValidatorManagerOwnership(PoAManager → StakingManager)`, then bring up the 2nd L1
  validator and register it through the full P-Chain round trip. Stake is the bridged native — fund
  the staker with `phase2/bridge.sh`. The L1 signing set grows, so the relayer's tracked-peers/
  quorum get revisited then.
- **Phase 4 (settlement):** payer on C-Chain pays a distinct payee on the L1, reusing the Phase-2
  bridge end to end.
- Full Phase-2 design + adversarial review + as-built results: `docs/PHASE2.md`.
