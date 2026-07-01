# DOCKER-REBUILD — Isolated, Dockerized, PoS-from-Start Redeploy

> **Branch:** `docker-rebuild`  ·  **Living file:** `~/work/DOCKER-REBUILD.md` (plan + progress + log)
> **Status:** PLAN ONLY — do **not** initialize/execute until the user says so.
> On initialize: use this file as the single source of truth for plan/progress/log.

---

## Context

The current environment is a live, working 4-phase Avalanche L1 (C-Chain + one L1 subnet, ICM relayer, signature-aggregator) run from **tmux** via **tmpnetctl**. Its fragility is structural: `tmpnet` assigns **dynamic HTTP/staking ports** that churn on every restart (gotcha **G4**), it is not reboot-tolerant, and stabilizing it (e.g. the `phase3/track-node1.sh` port-refresh dance) is pure workaround.

Rather than migrate the running stack, we will **bootstrap a brand-new, fully isolated deployment in Docker** that lives *alongside* the existing tmux network (the server has ample space; the two never share network-id, ports, or data). The Docker stack is brought up to a **stable baseline** — **C-Chain + L1 with the ICTT native-token bridge in place (Phase-2 equivalent) and 2 validators that are PoS-governed from the start** — from which *any* of the required goals (Phases 1–4 verification gates) can be demonstrated.

**Intended outcome:** a `docker compose` stack with static ports, named-volume persistence, `restart` policies + healthchecks, standardized logs/metrics, and updated tooling/docs — giving simpler observability, standardized operation/deployment, and fault- + reboot-tolerance, with **zero changes to the existing running resources**.

---

## Goal / target end-state (done-when)

The stack is "at baseline" when, on a **fresh** isolated network:

- [ ] Primary network of **2 nodes** (`node0`, `node1`) healthy in containers, **static ports**, both tracking the L1 subnet.
- [ ] L1 chain producing blocks (chainId 99001, genesis reused unchanged).
- [ ] **2 validators Active** in both P-Chain state and the `ValidatorManager` contract, at **weight 100/100** (parity), registered at **ConvertSubnetToL1** (no churn cap).
- [ ] Set is **PoS-governed**: `ValidatorManager.owner == NativeTokenStakingManager` (no PoAManager; no live PoA→PoS handoff performed).
- [ ] **ICTT native-token bridge live** (Teleporter + `ERC20TokenHome` on C-Chain, `NativeTokenRemote` on L1, collateralized) — the ERC-20 is the L1 native gas token.
- [ ] Relayer + signature-aggregator containers healthy, reaching ≥67% quorum on both signing subnets.
- [ ] `docker compose down && up` and a host reboot both bring the whole stack back **without manual port fixups** (state persists on named volumes).
- [ ] From this baseline, Phase-4 settlement (`settle.sh forward|return`) and every phase verification gate can be run.

---

## Key design decisions (verified against pinned sources)

1. **Parallel, isolated, non-destructive.** New network-id, ports, data volumes, deployer key. The running tmux stack is never touched. Honors "no changes to existing running resources" in the strictest sense.
2. **2 validators at conversion (not via late staking).** `platform-cli subnet convert-l1` accepts comma-separated multi-validator lists (`/opt/fde/repos/platform-cli/cmd/subnet.go:302-369`). Register **both** node0+node1 at conversion, weights `100,100`. `initializeValidatorSet` only checks *aggregate* churn (`ValidatorManager.sol:270-276`), so parity at genesis-conversion is valid. **Eliminates** the original's weight-20 churn cap.
3. **PoS-governed from the start; drop `PoAManager`.** `initializeValidatorSet` is `public` (`ValidatorManager.sol:208`), so the 2-validator set ingests regardless of owner. Deploy `ValidatorManager` (admin = deployer EOA, temporary), `NativeTokenStakingManager` + `ExampleRewardCalculator`, ingest the set, then **one direct** `ValidatorManager.transferOwnership(NativeTokenStakingManager)` (it's `Ownable`). No PoAManager, no `handoff.sh`.
   - Nuance: the two baseline validators are **conversion-origin** (PoS-*governed*, not PoS-*staked* → not reward-eligible; `StakingManager.sol:335-338`). This is the simplest, most stable baseline. If a reward-eligible *staked* validator is later required, add a 3rd via the real stake flow **after** native exists (kept as an optional extension, not baseline).
4. **Static ports + DNS bootstrap** retire G4 permanently. Long-lived nodes run **avalanchego directly** (not under tmpnet) with explicit `--http-port/--staking-port`, bootstrapping each other by compose **service DNS** (`node0:9651`, `node1:9651`). NodeID/BLS identity is IP-independent, so DNS wiring doesn't affect on-chain identity.
5. **Reuse pinned binaries + plugin as-is (no rebuild).** All artifacts are x86-64 glibc ELF (max GLIBC_2.34); base image **`debian:12-slim`** (glibc 2.36, matches upstream Dockerfiles). Binaries + the subnet-evm `.so` plugin are **bind-mounted read-only** from `/opt/fde/repos` (and `run/plugins/<vmid>`). Satisfies "pinned versions only." VMID `srEXi…` is **reused** (same binary → still unique blockchainID per creation).
6. **Genesis reused unchanged** (`phase1/genesis.json`): Native Minter + Warp precompiles, post-Durango timestamp (resolves G7c). No genesis surgery.

---

## Isolation parameters (must differ from the running stack)

| Concern | Running (tmux) | Docker stack (new) | Why |
|---|---|---|---|
| network-id | 88888 (tmpnet default) | **88889** | Avoid peering/log confusion; propagate to `initl1`/`registerl1 -network-id` + `env.sh` |
| node RPC (host-published) | ~:39779 / :32967 (dynamic) | **127.0.0.1:19650 / :19652** | No host collision |
| node staking | ~:38315 / :32943 (dynamic) | container-internal **:9651** (not host-published) | Inter-node via docker DNS |
| sigagg api / metrics | :8090 / :8081 | **:18090 / :18081** | Fixed in scripts → would collide |
| relayer api / metrics | :8080 / :9090 | **:18080 / :19091** | Fixed in scripts → would collide |
| data dir | `run/networks/…` | named volumes `node0-data`,`node1-data`,`relayer-storage` | Container-isolated persistence |
| working state | `run/` | `docker/run/` (own `env.sh`, deployer key, configs) | No clobber of live `env.sh`/`latest` symlink |
| deployer key | existing | **fresh key (nonce 0)** | Deterministic per-chain addresses |
| VMID / plugin | `srEXi…` | **reuse same plugin** | Same binary is fine; blockchainID still unique |
| subnet/chain IDs, contract addrs | — | **auto-fresh** (derived) | No action needed |

---

## Architecture — the Docker Compose stack

Compose project `avax-l1-docker`, one user-defined bridge network `l1net`, service DNS names as hostnames.

```
services:
  node0   (validator, tracks subnet)   image: avax-node   ports: 127.0.0.1:19650->9650
  node1   (validator, tracks subnet)   image: avax-node   ports: 127.0.0.1:19652->9650
  sigagg  (signature-aggregator)       image: avax-sigagg ports: 127.0.0.1:18090->8090, 18081->8081
  relayer (icm-relayer)                image: avax-relayer ports: 127.0.0.1:18080->8080, 19091->9090
volumes: node0-data, node1-data, relayer-storage
```

- **Images:** thin, `FROM debian:12-slim` + `ca-certificates` (mirror upstream `/opt/fde/repos/icm-services/{relayer,signature-aggregator}/Dockerfile`). Binaries + plugin **bind-mounted read-only** from `/opt/fde/repos` and the copied plugin dir — nothing is rebuilt.
- **node containers:** run `avalanchego` directly with static `--http-port=9650 --staking-port=9651 --http-host=0.0.0.0 --public-ip=<service-name> --network-id=88889 --track-subnets=<SUBNET_ID> --plugin-dir=/plugins --data-dir=/data --genesis-file=/cfg/primary-genesis.json --chain-config-dir=/cfg/chains` and bootstrap-ips/ids pointing at the peer's `nodeN:9651`. Identity (staking TLS + BLS signer key) lives on the node's volume under `/data/staking/`.
- **restart policy:** `unless-stopped` on all four → reboot tolerance.
- **healthchecks:** nodes → `GET /ext/health` (and `info.isBootstrapped` for chain `hDd9…`); relayer/sigagg → their metrics/api port. `depends_on: condition: service_healthy` orders relayer/sigagg after nodes.
- **networking:** nodes reference each other by DNS; `--network-allow-private-ips` (configs already set `allow-private-ips:true`) since compose IPs are private.

**Bootstrap of a *fresh* network (genesis + keys):** the primary-network genesis (initial validators = our 2 nodes with their staking/BLS keys, funded `ewoq`) is generated **once** by a one-shot init step using `tmpnetctl` (the existing, sanctioned tool — not avalanche-cli) into the volumes; the long-lived node containers then run `avalanchego` **directly** against those volumes with static ports.
- *Recommended:* Model 1 — tmpnetctl one-shot for genesis/key materialization, then static-port direct run (proven technique, least new code).
- *Alternative (flag for decision):* Model 2 — fully hand-rolled primary genesis + keygen, zero tmpnet dependency (more Docker-native, more authoring risk). Decide at implementation.

---

## Bootstrap sequence (the build, once initialized)

Adapts the existing phase scripts; run by an orchestrator (`docker/bootstrap.sh` + one-shot compose job), idempotent, writing state to `docker/run/env.sh`.

1. **Isolation setup** — fresh `docker/run/` tree, fresh deployer key (nonce 0), chosen ports/network-id (88889). Copy plugin to a bind-mount dir.
2. **Materialize + launch 2 nodes** — generate primary genesis + staking/BLS keys (Model 1), start `node0`/`node1` containers with static ports; **both** track the subnet from the start (extend `phase1/launch.sh:43-46`, which currently tracks only node0). Wait for health.
3. **Create subnet + L1 chain** (`phase1/launch.sh:39-54`), genesis unchanged.
4. **Precompute `ValidatorManager` address**; deploy `ValidatorMessages` (lib) + `ValidatorManager` linked at the committed nonces (adapt `phase1/deploy.sh`, **drop the PoAManager deploy**). Deploy `ExampleRewardCalculator` + `NativeTokenStakingManager` (`phase3/deploy-staking.sh:26-36`).
5. **ConvertSubnetToL1 with BOTH validators** — fetch each node's BLS PoP via `info.getNodeID` (as `launch.sh:57-58` does for node0; repeat for node1); call `subnet convert-l1` with comma-separated pairs, weights `100,100`.
6. **`ValidatorManager.initialize`** (admin = deployer EOA), **`NativeTokenStakingManager.initialize`** (manager = ValidatorManager).
7. **`initializeValidatorSet`** ingesting the SubnetToL1Conversion Warp message — **extend `phase1/initl1/main.go`** to carry **both** initial validators, in **NodeID-byte-sorted order** (must match `convert-l1`'s sort, `subnet.go:357`), for both the conversion-ID hash (`initl1/main.go:98-107`) and the `initializeValidatorSet` calldata (`:129-138`). Requires sigagg up.
8. **`ValidatorManager.transferOwnership(NativeTokenStakingManager)`** — direct `Ownable` call from deployer EOA. Set now PoS-governed.
9. **ICTT bridge (Phase-2 equivalent)** — run `phase2/deploy-teleporter.sh`, `deploy-ictt.sh`, `start-relayer.sh`, `register-collateralize.sh` (repointed at the Docker RPC/DNS endpoints and the new `env.sh`). Native gas token live.
10. **Baseline verification** (see below), then commit progress to this file.

---

## Files to create / change

**New (under `~/work/docker/`):**
- `docker-compose.yml` — the 4 services, volumes, healthchecks, restart, ports above.
- `images/{node,relayer,sigagg}.Dockerfile` — `debian:12-slim` + `ca-certificates` (mirror upstream Dockerfiles).
- `bootstrap.sh` — orchestrates steps 1–9; writes `docker/run/env.sh`.
- `run/` — generated `env.sh`, deployer key, `relayer-config.json`, `sigagg-config.json` (DNS endpoints, new ports), chain config dir.
- `verify.sh` — the baseline gate (below).

**Changed (copied into the docker build path, originals untouched):**
- `phase1/launch.sh` → both nodes track subnet; `convert-l1` extended to 2 validators.
- `phase1/initl1/main.go` → accept 2 `-node-id/-bls-pub/-weight` sets; 2-element sorted `InitialValidators`; `-admin` = deployer EOA (not PoAManager); `-network-id` from param (88889).
- `phase1/deploy.sh` → drop PoAManager; keep precompute/nonce trick for `ValidatorManager`.
- Relayer/sigagg configs → `127.0.0.1:PORT` → `node0:9650`/`node1:9651` DNS + new ports; `storage-location` → volume.

**Unnecessary now (removed from the flow):** `phase3/handoff.sh`, `phase3/fund-staker.sh`, `phase3/register-validator.sh`, `registerl1` round-trip tool, `phase3/track-node1.sh`, the G17 P-Chain-height workaround.

**Tooling & docs (per CLAUDE.md "keep docs current"):**
- Parameterize `tools/*.sh` to source the Docker `env.sh` (point at the new stack) — a `--stack docker` selector or a separate env file.
- Update `docs/ARCHITECTURE.md`, `docs/ROADMAP.md`, `docs/REQUIREMENTS.md`, `docs/GOTCHAS.md` to describe the Docker stack and the PoS-from-start deltas.
- `DOCKER-REBUILD.md` is the living plan/progress/log (this file).
- Note the operating-model shift in `CLAUDE.md` (long-running processes now in Docker containers with `restart` policies rather than tmux, for the Docker stack).

---

## Observability, fault- & reboot-tolerance

- **Observability:** unified `docker compose logs -f`; container healthchecks surface status in `docker compose ps`; existing Prometheus metrics exposed (relayer `:19091`, sigagg `:18081`). *Optional extension (needs decision — pulls external images):* a Prometheus+Grafana service scraping node/relayer/sigagg metrics.
- **Fault tolerance:** healthchecks + `depends_on: service_healthy` restart unhealthy containers and order startup; a crashed relayer/sigagg is auto-restarted and resumes from `relayer-storage`.
- **Reboot tolerance:** `restart: unless-stopped` + Docker daemon enabled at boot (rootless service already active) + state on named volumes + **static ports** ⇒ full stack returns after reboot with no manual fixups (the whole reason for leaving tmpnet).

---

## Verification (how to test end-to-end)

`docker/verify.sh` asserts the baseline, then exercises a goal:

1. **Health/isolation:** all 4 containers healthy; new stack ports respond; running tmux stack untouched (its ports/PIDs unchanged).
2. **2 validators, parity, PoS-governed:** P-Chain `getCurrentValidators` → 2 entries; `ValidatorManager.getValidator` → both Active, `l1TotalWeight == 200`; `ValidatorManager.owner() == NativeTokenStakingManager`.
3. **Native gas token:** fresh L1 account (0 native) funded **only** by bridging cash C→L1 mints native; it then pays its own L1 gas (`getTotalMinted` Δ == cash-locked Δ; `getIsCollateralized() == true`).
4. **Settlement (Phase-4 goal on the new stack):** `settle.sh forward <payer_pk> <payee_l1> <amt>` then `settle.sh return <payee_pk> <payer_c> <amt>`; assert both-chain balances.
5. **Reboot drill:** `docker compose restart` (and, if permitted, a host reboot) → stack returns healthy, L1 keeps producing, no port edits.

---

## Risks & open decisions (resolve during implementation)

- **Fresh-genesis bootstrap model** — Model 1 (tmpnetctl one-shot, recommended) vs Model 2 (hand-rolled genesis). Decide before step 2.
- **Reward-eligibility** — baseline validators are conversion-origin (not reward-earning). Add an optional 3rd *staked* validator only if rewards on the baseline are required.
- **External images for Grafana** — mild tension with "no external sources"; default is metrics-ports-only unless the user opts in.
- **Registry/base-image pull** — confirm `debian:12-slim` is pullable (or load from a local tar) in this environment before build.
- **initl1 multi-validator sort** — the 2-element `InitialValidators` **must** match `convert-l1`'s NodeID-byte sort exactly, or `initializeValidatorSet` reverts on `conversionID` mismatch.

---

## Progress log
_(append dated entries here as work proceeds; this section is the running log once initialized)_

- 2026-07-01 — Plan drafted and approved (PLAN ONLY). Awaiting decision to initialize the build.
