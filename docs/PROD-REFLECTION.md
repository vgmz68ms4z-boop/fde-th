# PROD-REFLECTION — what would change if this build carried real value

> A production-readiness reflection on **this** project (not a hypothetical), traced from the very
> first thing that happens — the launch of the **C‑P‑X primary network** — forward through Phase 3.
> It reuses the technique from the $COINX discussion: for each real choice we made, state the **demo
> shortcut**, the **production change**, and **why**. This is a hardening map, not a rewrite; the
> mechanisms we built (ICTT native peg, PoA→PoS handoff, the L1↔P staking round trip) are the right
> primitives and carry over. Grounded in `ARCHITECTURE.md`, `GOTCHAS.md` (G1–G17), `PHASE2.md`,
> `PHASE3.md`, `phase1/genesis.json`, and the scripts. Severity-ranked backlog at the end.

**Legend per item:** **Demo** (what we did + why it was fine here) → **Prod** (the change) → **Why**.

---

## 0. The C‑P‑X starting point — "launch" means something different in production

This is the single biggest reframing, and it changes everything downstream.

- **Demo:** we *launched our own* primary network — a **2-node `tmpnet`** (C‑Chain, P‑Chain, X‑Chain)
  where **node1 exists only so the signature-aggregator can bootstrap** (`info.peers` is empty on a
  1-node net — G7d), with **dynamic ports** (G4) and ephemeral process dirs. node0 is effectively the
  whole primary network.
- **Prod:** you do **not** launch C‑P‑X. The L1 is deployed as a **subnet/L1 on Avalanche mainnet**
  (Fuji for staging). The P‑Chain and C‑Chain are Avalanche's real ones; you *join* them.
- **Why it matters:** the P‑Chain is the **root of trust** for this entire design — it registers the
  validator at conversion, processes `RegisterL1ValidatorTx`, and its state is what warp messages
  attest (G16/G17). Securing it with **two nodes we control** is the largest trust gap in the build:
  whoever holds those two nodes controls validator registration and can forge P‑Chain-sourced
  attestations. On mainnet that root of trust is thousands of independent validators.
- **Knock-ons for production:**
  - Real **AVAX** is needed for P‑Chain fees (subnet creation, the `--balance` on
    `RegisterL1ValidatorTx`) — funded from a real, custodied account, not `ewoq`.
  - No genesis control over C‑P‑X; the C‑Chain is where **$COINX actually circulates**, so the ICTT
    **home** contract holds real user assets.
  - Node/CLI versions must be **pinned to the live network** — we ran on a version skew
    (platform-cli built vs avalanchego 1.14.1, node 1.14.2 — G9) that was "benign so far"; on mainnet
    that is not an acceptable posture.

---

## 1. Phase 1 — L1 genesis, keys, and the validator manager

### 1a. Genesis pre-mints 100M native to a single EOA
- **Demo:** `phase1/genesis.json` allocs **1e26 wei (100,000,000 native)** to the deployer EOA
  `0x0948…4BC1`; that pre-mint is later "backed" by locking 1e26 cash (`initialReserveImbalance`).
- **Prod:** launch **reserve-exact** — near-zero genesis native — and let **all** native enter via
  the bridge (backed 1:1 by construction). If any genesis native is unavoidable, its recipient is a
  **treasury multisig**, and the matching cash is locked by a custodian *before* launch.
- **Why:** a pre-mint that isn't backed at genesis is trusted, unbacked money; sending it to a plain
  EOA means one key controls 100M units of a pegged real asset. Reserve-exact-from-zero removes the
  trust assumption entirely (see also 2a).

### 1b. The Native Minter admin is a single EOA, immutable in genesis
- **Demo:** `contractNativeMinterConfig.adminAddresses = [deployer EOA]` — that key can mint
  unlimited native.
- **Prod:** the minter admin is a **timelock + multisig**, scoped so the only *enabled* minters after
  setup are the ICTT remote (and the StakingManager only if rewards are minted — see 3c), then the
  admin role is **renounced or locked**.
- **Why:** this is the most dangerous privilege on the chain — unbounded mint of the gas/settlement
  token. A single EOA here is a single key away from infinite unbacked money.

### 1c. Base fees are burned; interacts with the peg
- **Demo:** genesis `feeConfig` sets no fee recipient → subnet-evm **burns** the base fee. We noted
  (G13) that burning only *reduces* circulating native, keeping the home "reserve-sufficient."
- **Prod:** with a pegged native, burning permanently destroys backed native, so locked cash slowly
  exceeds circulating native — the peg drifts to **over-collateralized and cash gets stranded**.
  Decide a fee policy: route base fees to a **treasury/validators** (`allowFeeRecipients`) instead of
  burning, or add a governance **reconciliation sweep** of the excess collateral.
- **Why:** "safe but stranded" is fine for a demo; for real money the stranded cash is real value with
  no owner defined. It's a monetary-policy decision that must be made deliberately, not defaulted.

### 1d. Deploy pipeline relies on precomputed nonce ordering
- **Demo:** the ValidatorManager address is committed into the conversion ID before it exists, so we
  **precompute `address(deployer, nonce 0)`**, link the library at nonce-1, and deploy in a fixed
  nonce order (G7/G7b). A single stray tx from the deployer breaks the committed address (recorded
  key-isolation concern).
- **Prod:** use **CREATE2 (salted, deterministic)** so the address is independent of nonce ordering,
  driven by an auditable deployment pipeline (scripted, dry-run on Fuji, reproducible), not manual
  `forge create` ordering.
- **Why:** nonce-order fragility is an operational footgun that a mis-sequenced or concurrent tx turns
  into a bricked launch; CREATE2 removes the coupling.

### 1e. Contracts are non-proxy (not upgradeable); PoAManager owner is one EOA
- **Demo:** deployed direct, no proxy — "the handoff is an ownership transfer, not an upgrade"
  (ARCHITECTURE #2). PoAManager is owned by the admin EOA.
- **Prod:** deploy the value-/authority-bearing contracts **behind proxies with a governance-owned
  ProxyAdmin + timelock**, and make PoAManager's owner a **multisig/governance**.
- **Why:** immutable contracts holding real value can't be patched when a bug is found; guarded
  upgradeability (timelock + multisig, transparent) is the standard tradeoff for real deployments. A
  single EOA owning the PoA path is a single-key takeover of the validator set.

### 1f. Churn is not rate-limited over time
- **Demo:** `initl1` initializes the ValidatorManager with `churnPeriodSeconds = 0`,
  `maximumChurnPercentage = 20`. With period 0 the churn budget **resets every call** — only a
  per-call 20% cap, no time-based limit.
- **Prod:** set a real **churn window** (e.g. hours) so validator-set weight changes are rate-limited
  across time.
- **Why:** it's a security parameter — a real window stops an attacker from rapidly grinding stake to
  swing or seize the validator set within a short span.

---

## 2. Phase 2 — the ICTT bridge and collateral

### 2a. `initialReserveImbalance` = the trusted pre-mint, and it's immutable
- **Demo:** set to **1e26** to cover the genesis pre-mint (G13), locked by `ewoq`. It's
  constructor-only and the contract **doesn't read native supply — it trusts the number**.
- **Prod:** with reserve-exact launch (1a), `initialReserveImbalance = 0` and the whole "pre-mint then
  collateralize" step disappears. If it must be nonzero, the value is **audited** (it can never be
  changed) and the backing cash is locked by a custodian multisig before the remote goes live.
- **Why:** an immutable, operator-supplied number that silently under-collateralizes the bridge if
  wrong is exactly the kind of parameter that needs zero or an audit — not a best-effort estimate.

### 2b. The entire cash supply is held by a publicly-known key
- **Demo:** `ExampleERC20` mints **1e28 cash to `ewoq`** — and `ewoq`'s private key is *public*
  (built into tmpnet/platform-cli). `ewoq` is the C‑Chain operator, cash treasury, and P‑Chain signer.
- **Prod:** the cash is **real $COINX**; the treasury and all operator roles are **HSM/KMS + multisig**
  under a real custodian, with KYC/AML and reserve attestation obligations.
- **Why:** anyone can spend a publicly-known key. This is the most immediately catastrophic demo
  shortcut if copied to production — instant, total loss of the bridged asset.

### 2c. Single relayer, single aggregator, single key, tmux
- **Demo:** one relayer (dedicated key) + the embedded/standalone sig-aggregator, run as **tmux
  processes** on dynamic ports; quorum reached because both toy nodes are tracked (G14).
- **Prod:** **multiple independent relayers** (ideally different operators — a censoring/dead relayer
  can delay bridge *and* validator messages), **redundant aggregators** behind a load balancer,
  supervised (systemd/k8s), static DNS, funded/rotated keys, health checks + auto-restart.
- **Why:** the relayer is a **liveness dependency** for both the bridge and validator onboarding; a
  single point of failure (or a single censor) can stall settlements and set changes.

### 2d. The remote's mint authority
- **Demo:** `setEnabled(remote)` grants the `NativeTokenRemote` mint rights; mints are gated only by
  warp-verified messages from the home.
- **Prod:** **audit** this wiring (it's the "mint from a cross-chain message" surface — a bug is a
  mint-infinite bug), add **real-time collateralization monitoring** (assert
  `locked cash == genesisNative + minted`) and a **pause/circuit-breaker** if the invariant diverges.
- **Why:** the security of the minted native reduces to (i) the L1 validator set that signs, and (ii)
  the home's collateral accounting — both need to be watched continuously with real value at stake.

*(Kept as-is: funding infra by transfer, never `mintNativeCoin` — G13 — is already correct for
production; and the reserve-exact invariant is the right model, just start it from zero.)*

---

## 3. Phase 3 — PoS handoff and staking economics

### 3a. Irreversible handoff to a bare StakingManager; bootstrap validator stranded
- **Demo:** `transferValidatorManagerOwnership(→ StakingManager)` is **one-way** (only `PoAManager`
  can move ownership, and it loses ownership in the act); afterward node0 is **reweight-frozen**
  (removable but not reweightable), and node0 holds **83% of weight** (100 of 120).
- **Prod:** own the ValidatorManager via **governance (timelock + multisig / on-chain gov)** — not a
  bare contract — so the migration is reversible and the set stays manageable; don't strand a
  dominant bootstrap validator.
- **Why:** an irreversible transfer to an unupgradeable contract with a permanently-dominant validator
  is unacceptable for a set securing real value; it's a governance and liveness hazard. (Already the
  headline hardening item in `PHASE3.md`.)

### 3b. Two validators, churn-capped, centralized
- **Demo:** node1 joins at **weight 20** (churn cap), node0 stays at 100 — a demonstration set, not a
  secure one. Reward/uptime/slashing paths are wired but **never exercised** (`ExampleRewardCalculator
  (100)` is a toy).
- **Prod:** a **decentralized set** of many independent validators, meaningful stake distribution, no
  dominant/frozen node, and the full lifecycle **exercised**: delegation, uptime enforcement,
  slashing, removal + reward accrual, tuned `weightToValueFactor`/min/max stake for real economic
  security.
- **Why:** two validators (one of them dominant and frozen) provide no meaningful Byzantine fault
  tolerance; PoS security *is* the decentralization + cost-to-attack of the set.

### 3c. Staking rewards are MINTED — and that breaks our peg (the sharpest issue)
- **Demo:** rewards are minted via the Native Minter (`NativeTokenStakingManager`), noted as
  "deliberate separate issuance the bridge doesn't track" (PHASE2 decision).
- **Prod:** our native is **pegged 1:1 to bridged cash** (reserve-exact). Minting reward native makes
  `circulating native > locked cash` → **the peg becomes fractional** and native is no longer fully
  redeemable. Resolve it: pay rewards from a **pre-funded (bridged) reward pool**, denominate rewards
  in a **separate token**, or explicitly redefine native as *not* a 1:1 claim and design monetary
  policy accordingly.
- **Why:** this is a direct contradiction between the Phase-2 invariant and the Phase-3 reward design.
  It's harmless in a demo but is a genuine economic-design decision that must be made before any real
  value flows — and it feeds back into 1b (the minter admin's scope).

### 3d. Keys and ops in the round trip
- **Demo:** `ewoq` (public key) pays the `RegisterL1ValidatorTx` balance; the **staker key is
  generated in-repo** and persisted in plaintext `run/env.sh`; node1 joins via a **single-node
  restart with dynamic-port churn** (`track-node1`), and we hit the **proposerVM height lag** (G17) on
  the idle P-Chain.
- **Prod:** staker/operator keys are **HSM/custody**; nodes run under supervision with **stable
  endpoints** (rolling restarts, not dynamic-port churn); the registration tooling has **retry/backoff
  + monitoring** (G17 disappears on a busy chain but tooling shouldn't assume liveness).
- **Why:** plaintext keys and ephemeral ports are demo conveniences; with real stake the staker key is
  value-bearing and the node is a production service.

---

## Cross-cutting (every phase)

- **Custody & keys — the recurring theme.** `ewoq` (public key), plaintext deployer/staker keys,
  single relayer key, EOA minter/PoA admins. Production: **HSM/KMS everywhere; multisig/governance for
  any role that holds value or authority; no committed private keys.** This single change touches
  Phases 0–3.
- **Governance & upgradeability.** Timelock + multisig owning the minter admin, the PoAManager/
  ValidatorManager (via ProxyAdmin), and the bridge; a public upgrade process.
- **Availability & infra.** Redundant relayers/aggregators, supervised services, static endpoints,
  monitoring/alerting, auto-restart, on-call, tested pause/upgrade drills.
- **Monitoring & circuit-breakers.** Real-time collateralization ratio, validator-set/consensus
  health, relayer liveness; automatic pause on invariant breach.
- **Assurance.** Audits + (for the mint/collateral math) **formal verification** of the ICTT +
  validator-manager + genesis precompile config; reproducible, audited deployment pipeline (CREATE2);
  version pinning + CI (close the G9 skew).
- **Compliance/legal.** Bridging a real circulating currency pulls in custody licensing, KYC/AML, and
  reserve attestation — which in turn dictates who may hold the treasury/admin keys.

---

## Prioritized hardening backlog

**P0 — must fix before any real value touches the system**
1. **Custody:** replace every key (`ewoq`, deployer, staker, relayer) with HSM/KMS + multisig; remove
   all committed private keys. (§0, §2b, §3d, cross-cutting)
2. **Lock down the Native Minter admin** → timelock/multisig, scope to the remote (+ StakingManager
   iff rewards minted), then renounce. (§1b)
3. **Resolve rewards-vs-peg:** decide how staking rewards are paid without diluting the 1:1 backing.
   (§3c)
4. **Remove the trusted genesis pre-mint:** launch reserve-exact (§1a) ⇒ `initialReserveImbalance = 0`
   (§2a); treat the bridge's funded capacity as a monitored supply cap.
5. **Audit** the ICTT + validator-manager + genesis config before launch. (cross-cutting)

**P1 — required for a credible production launch**
6. Governance-owned, **upgradeable** ValidatorManager/PoAManager + bridge (timelock + multisig +
   proxies); make the PoA→PoS handoff reversible/migration-capable. (§1e, §3a)
7. **HA relayers/aggregators** + monitoring + **circuit-breaker** on the collateral invariant. (§2c,
   §2d)
8. **Decentralize the validator set**: many independent validators, real stake economics, a real
   **churn window** (§1f), and exercised slashing/uptime/removal. (§3b)
9. Deploy on **Avalanche Fuji → mainnet** (inherit P‑Chain security), not a self-run 2-node primary
   network. (§0)

**P2 — hardening & hygiene**
10. Fee policy for a pegged native (route vs burn + reconciliation). (§1c)
11. **CREATE2** deterministic deploys + reproducible/audited pipeline; drop nonce-order coupling. (§1d)
12. Version pinning + CI to the target network (close G9). (§0)
13. Production ops: supervised services, stable endpoints, rolling restarts (retire dynamic-port
    churn); registration tooling retry/backoff. (§3d)
14. Validator-set decentralization roadmap (delegation to parity, permissionless/governed onboarding).
    (§3b)
15. Compliance/custody-licensing track alongside the technical one. (cross-cutting)

---

*Companion docs: per-phase design + as-built results in `PHASE2.md`/`PHASE3.md`; non-obvious issues in
`GOTCHAS.md` (G1–G17); component/version map in `ARCHITECTURE.md`. This reflection is deliberately
critical — the demo optimized for "prove each mechanism once"; production optimizes for "no single
key, contract, or operator can break the peg or seize the set."*
