# WRITEUP — PoA L1 with a C-Chain ERC-20 as the future gas/stake token

> Status: **Phases 0–1 complete** (PoA L1, one validator). Phases 2–4 (ERC-20 as native gas,
> PoA→PoS, cross-chain settlement) are designed but not yet built — this writeup will grow as
> they land. Detail lives in `docs/` (`ARCHITECTURE.md`, `ROADMAP.md`, `GOTCHAS.md`,
> `REQUIREMENTS.md`); reproducible scripts in `phase1/`; operator tooling in `tools/`.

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

## What works / what doesn't
**Works (verified — `phase1/verify.sh`):** L1 produces blocks; **exactly one validator** in both
P-chain state (`getCurrentValidators` = 1, weight 100) and the contract (`getValidator` Active,
`l1TotalWeight` 100); **admin controls the set** — a non-owner or the bare admin EOA calling the
manager directly reverts `OwnableUnauthorizedAccount`, while the admin **via PoAManager** passes
both ownership gates (only a churn business-rule stops the no-op).

**Not yet:** Phases 2–4. Also, `tools/validator-admin.sh` performs only the L1-side `initiate*`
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

## Next steps
**Phase 2 (ERC-20 → native gas via ICTT) is designed and adversarially reviewed** — full plan,
fixes, and review verdict in `docs/PHASE2.md` (`ERC20TokenHome` on C-Chain ↔ `NativeTokenRemote`
wired to the Native Minter on L1 + ICM relayer; built on the running L1, no re-genesis; one
ERC-20 supply sized to back gas, staking, and settlement). Then Phase 3 (PoA→PoS + staked
validator) and Phase 4 (cross-chain settlement). See also `docs/ROADMAP.md` → *Next steps* and the
validator-admin completion (round-trip) flow.
