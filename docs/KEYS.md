# KEYS.md — Canonical Key / Account Registry

The single source of truth for **which key is used where, and why**, for this build. Every address
below was validated live (`cast wallet address <pk>` matches `run/env.sh`; genesis / subnet owner /
relayer config read directly). Do not duplicate identity facts in other docs — link here.

**Deliberate design:** four distinct EOAs, isolated by chain and by role, so that no single key
mixes P-Chain authority, C-Chain custody, L1 deployment, and message delivery. This keeps the L1
contract addresses deterministic (see the deployer note) and mirrors how these roles would be split
across custody boundaries in production.

## At a glance

| Key | Address | Chain(s) | Private material | One-line role |
|---|---|---|---|---|
| **deployer** | `0x09489ada24899f74B5d9c37c348a4e5b2a6F4BC1` | L1 EVM only | `run/deployer.hex` → `run/env.sh:DEPLOYER_PK` | Owns/deploys everything on the L1; Native-Minter admin; PoA admin |
| **ewoq** (tmpnet built-in) | `0x8db97C7cEcE249c2b98bDC0226Cc4C2A57BF52FC` / `P-custom18jma8…` | P-Chain + C-Chain | well-known key, hardcoded `phase2/_common.sh:14` | P-Chain signer & subnet owner; C-Chain operator & cash holder |
| **relayer** | `0x49C983551B8B34cE4B4100805D0d3E7E6B99f3BF` | C-Chain + L1 | generated at runtime → `run/env.sh:RELAYER_PK` | Signs ICM message deliveries on both chains |
| **staker** | `0xA3A428dAa1A0AF2A22fC5a70B9C216481627928b` | L1 EVM only | generated at runtime → `run/env.sh:STAKER_PK` | Stakes bridged native; drives the node1 registration round trip |
| **node0 BLS** | pub `0x826295c9…7f8afb90…` | L1 consensus | tmpnet-generated, in node flags file | BLS signer of the sole PoA/L1 validator |
| **node1 BLS** | pub `0xa7174131…8506f7db…` | L1 consensus | tmpnet-generated, in node flags file | BLS signer of the staked (PoS) validator |

> The Teleporter base contract is deployed by **Nick's keyless method** (a pre-signed tx from
> `/opt/fde/repos/icm-services/tests/utils`); there is no controllable private key for it — it is
> only *funded* (by ewoq on C-Chain, by the deployer on L1) so it lands at its universal address.

---

## 1. deployer — `0x09489ada…4BC1`  (the L1's owner-of-record)

- **Storage:** raw hex in `run/deployer.hex`, exported to `run/env.sh` (`DEPLOYER_PK`/`DEPLOYER_EVM`);
  address also pinned in `phase1/launch.sh:18`. *Validated:* `cast wallet address` → matches env.
- **Scope:** the **L1 EVM only**. It is intentionally **not** funded on the C-Chain and never signs a
  P-Chain tx.
- **Roles (all on the L1):**
  - Genesis native alloc recipient — `1e26` wei (`phase1/genesis.json` alloc `0x52B7D2DCC80CD2E4000000`). *Validated live.*
  - **Native Minter admin** (`contractNativeMinterConfig.adminAddresses = [deployer]`). *Validated live* — this is the account that grants the ICTT remote its minter right via `setEnabled` (`phase2/deploy-ictt.sh`).
  - Deployer of the whole L1 contract set, in a fixed nonce order: `ValidatorManager` (nonce 0), `ValidatorMessages` lib (nonce 1), `PoAManager` (nonce 2) — `phase1/deploy.sh`; later `NativeTokenRemote`, `NativeTokenStakingManager`, `ExampleRewardCalculator` (`phase2/deploy-ictt.sh`, `phase3/deploy-staking.sh`).
  - **PoAManager `owner`** (constructor arg) → i.e. the **admin key** at the top of the PoA control chain `deployer → PoAManager → ValidatorManager`. *Validated live:* `PoAManager.owner() = 0x09489ada…`.
  - Signer of the PoA→PoS **handoff** (`PoAManager.transferValidatorManagerOwnership`, `phase3/handoff.sh`) and the funder (by plain transfer, never mint) of the relayer's L1 gas.
  - Default signer for the `tools/` admin scripts (`tools/_common.sh`).
- **Why this key:** a fresh, dedicated key keeps L1 addresses deterministic from nonce 0 — essential
  because the L1 conversion must commit the ValidatorManager's *precomputed* address before any block
  exists, so a stray tx from a shared key would break the precompute. Rationale: `docs/GOTCHAS.md`
  (G7/G7b), `docs/ARCHITECTURE.md` (dedicated-deployer decision). Making it the Native-Minter admin
  (rather than ewoq) keeps mint authority on the same isolated L1 key.

## 2. ewoq — `0x8db97C7c…52FC` / `P-custom18jma8…`  (built-in tmpnet funder)

- **Storage:** the well-known tmpnet/HardHat key, hardcoded as `EWOQ_PK`/`EWOQ_ADDR` in
  `phase2/_common.sh:14-15`; origin `avalanchego/genesis/genesis_local.go`. *Validated:* the hardcoded
  PK derives to `0x8db97C7c…52FC`. Prefunded `1e30` wei on the tmpnet C-Chain.
- **Roles:**
  - **P-Chain — the only P-Chain signer.** `subnet create`, `chain create`, **`subnet convert-l1`**
    (ConvertSubnetToL1), and Phase-3 `l1 register-validator` (pays the validator's P-Chain balance) —
    all `--key-name ewoq` (`phase1/launch.sh`, `phase3/register-validator.sh`).
  - **Subnet owner / control key** — `getSubnet` returns `controlKeys=[P-custom18jma8…]`, `threshold=1`,
    `managerAddress=<ValidatorManager>`. *Validated live.* (`P-custom18jma8…` is the P-Chain HRP form of
    the same secp256k1 key.)
  - **C-Chain operator & cash custodian** — deploys the `ExampleERC20` "cash" token and holds its full
    `1e28` supply (*validated live: totalSupply = 1e28*); deploys `ERC20TokenHome` and the C-Chain
    Teleporter registry; `approve` + `addCollateral` to collateralize the home; the bridge *send* signer
    (`phase2/bridge.sh`); and the Phase-4 treasury that funds each fresh payer.
- **Why this key:** it is the built-in funded key platform-cli/tmpnet expect on both the P- and
  C-Chains, so no faucet or extra funding step is needed. It stays confined to P-Chain + C-Chain; the
  L1 deploy/mint authority is deliberately the separate `deployer` key. Rationale: `docs/ARCHITECTURE.md`,
  `docs/PHASE2.md` (decision 3 — the deployer has no C-Chain balance, so ewoq is the C-Chain operator).

## 3. relayer — `0x49C983…f3BF`  (ICM delivery signer)

- **Storage:** generated once by `cast wallet new` (`phase2/start-relayer.sh`), persisted to
  `run/env.sh` (`RELAYER_PK`/`RELAYER_EVM`) and embedded as `account-private-key` in
  `run/relayer-config.json`. *Validated:* PK derives to `0x49C983…f3BF`; relayer config uses this key on
  **both** destination blockchains (C-Chain `HyLb…`, L1 `hDd9…`).
- **Roles:** signs the delivery transaction on each destination chain and is the Teleporter fee/reward
  recipient. Funded by plain transfers (C-Chain gas from ewoq, L1 gas from the deployer) — never by
  minting, to keep the bridge reserve exact.
- **Why this key:** a dedicated, exclusive relayer key (icm-services expects one) isolated from both the
  deployer and the P-Chain signer, so message delivery can never move validator-set or custody state.

## 4. staker — `0xA3A428…928b`  (the PoS staking EOA)

- **Storage:** generated at runtime (`phase3/fund-staker.sh`), persisted to `run/env.sh`
  (`STAKER_PK`/`STAKER_EVM`). *Validated:* PK derives to `0xA3A428…928b`.
- **Roles (all on the L1):** funded **only** by bridging `110` cash → native (the token's third role,
  on the Phase-2 rails); signs `initiateValidatorRegistration{value: 100e18}` (leg A, stake paid as
  `msg.value`) and `completeValidatorRegistration` (leg B); is the validator's P-Chain remove/disable
  owner and (by default) its reward recipient.
- **Why this key:** a dedicated staker proves the "spendable bridged native" claim — a fresh account
  with zero native except what the bridge minted goes on to stake and validate. In production this is an
  HSM/KMS-held key (flagged, not solved — local constraint; `docs/PHASE3.md`).

## 5–6. node0 / node1 BLS keys  (consensus signers)

- **Storage:** tmpnet-generated per node; the private signing key lives base64-encoded in each node's
  `flags.json` under its network dir. Public key + Proof-of-Possession are read **live** from the node
  (`info.getNodeID`) at launch/registration time — never hardcoded (`phase1/launch.sh`,
  `phase3/register-validator.sh`).
- **Roles:** node0 is the sole PoA/L1 validator's BLS signer (its pubkey+PoP populate ConvertSubnetToL1
  and `initializeValidatorSet`); node1 is the staked validator's BLS signer (pubkey feeds
  `initiateValidatorRegistration`, PoP feeds the P-Chain `register-validator`). The signature-aggregator
  collects these BLS signatures to build Warp quorums; because both signing legs are verified against the
  **L1 subnet** set (not the primary network — `docs/GOTCHAS.md` G16), node0 alone (100 of 120) suffices.

---

## Isolation matrix (who may touch what)

| | P-Chain authority | C-Chain cash custody | L1 deploy / mint | ICM delivery | Stake / validate |
|---|:--:|:--:|:--:|:--:|:--:|
| deployer | — | — | ✅ | — | — |
| ewoq | ✅ | ✅ | — | — | — |
| relayer | — | — | — | ✅ | — |
| staker | — | — | — | — | ✅ |

## Notes & known inconsistencies (accurate as of this doc)

- **Corrects earlier docs:** the Native-Minter admin and PoAManager owner is the **deployer**
  (`0x09489ada…`), **not ewoq**. Any "admin = ewoq" phrasing in older `REQUIREMENTS.md`/`ROADMAP.md`
  text is stale (written under an earlier assumption) and has been reconciled to this registry.
- `run/*.out` files are earlier-run snapshots — their subnet/chain IDs and RPC ports are stale. The
  **keys/addresses here are stable across runs**; only IDs/ports rotate (`run/env.sh` is the live copy).
- `phase3/registerl1/` carries an `-ack-mode` default (`subnet`) that differs from its README's
  `primary` example, and a different aggregator URL path than `phase1/initl1`. These are signer-set /
  endpoint choices, not additional keys; tracked in `docs/GOTCHAS.md` / `REVIEW.md`.
