# REQUIREMENTS — per-phase requirements & done-when

> **Phases 0–4 complete** — the four-phase build is done. Per-phase detail (plan + review + results)
> is in `docs/PHASE2.md` and `docs/PHASE3.md`; Phase 4 scripts in `phase4/`. Source of truth for the
> goal: `~/README-TASK.md`.

## Phase 0 — Prerequisites & fixes

| ID | Requirement | Done-when |
|----|-------------|-----------|
| P0.1 | subnet-evm VM plugin built and installed under the VM ID used at chain creation | Plugin binary exists at `~/work/run/plugins/<vmID>`; node loads it for the L1 chain |
| P0.2 | icm-contracts compiled offline (no external fetch — OZ vendored) | `forge build` succeeds; `ValidatorManager`, `PoAManager`, `ExampleERC20` artifacts in `out/` |
| P0.3 | Key + RPC plumbing | `ewoq` usable for P-chain (platform-cli) and EVM (cast/forge); local P-chain RPC URL known |
| P0.4 | Doc/housekeeping fixes | CLAUDE.md points at `docs/` + static NOTES; WRITEUP path resolved; findings recorded |
| P0.5 | Phase 0/1-scoped docs created | `ARCHITECTURE.md`, `REQUIREMENTS.md`, `ROADMAP.md` present and current |

## Phase 1 — Launch a Proof-of-Authority L1 with one validator

**Outcome (from brief):** L1 live and producing blocks with exactly one validator, under PoA,
with the admin key demonstrably controlling the validator set (via the validator manager).

| ID | Requirement | Done-when |
|----|-------------|-----------|
| P1.1 | Local Avalanche network running (tmux) | `tmpnetctl` network up; node URI / NodeID / BLS PoP captured |
| P1.2 | L1 genesis authored (subnet-evm) | Genesis JSON with chainId, feeConfig, **deployer** alloc (`0x09489ada…`, 1e26), `contractNativeMinterConfig` (admin=**deployer**), `warpConfig` (quorum 67) — verified live |
| P1.3 | Subnet created on P-chain via platform-cli | subnetID returned |
| P1.4 | Node tracks the subnet | `track-subnets=<subnetID>` set; node restarted and tracking |
| P1.5 | L1 chain created | blockchainID returned; L1 RPC live and producing blocks |
| P1.6 | Validator-manager contracts deployed on L1 | `ValidatorManager` + `PoAManager(owner=**deployer** `0x09489ada…`)` deployed; manager `initialize`d with owner=PoAManager |
| P1.7 | Subnet converted to L1 with one validator | `ConvertSubnetToL1Tx` accepted; single validator registered on P-chain |
| P1.8 | On-chain validator set initialized | `initializeValidatorSet` succeeds using the conversion warp message (aggregated via signature-aggregator) |
| P1.9 | **Verification** (`phase1/verify.sh`, asserted) | (a) L1 block height increasing; (b) exactly one validator in *both* P-chain state and `ValidatorManager.getValidator`; (c) an owner-gated PoAManager action succeeds from the **deployer/admin key via PoAManager** (reaches the churn business rule) and reverts `OwnableUnauthorizedAccount` from a non-owner |

**Gate:** After P1.9, stop and validate before any Phase 2 work. ✅ validated → Phase 2.

## Phase 2 — C-Chain ERC-20 becomes the L1 native gas token (ICTT) — ✅ COMPLETE

**Outcome (from brief):** an L1 tx demonstrably pays its gas from a *bridged* token balance.

| ID | Requirement | Done-when | Status |
|----|-------------|-----------|--------|
| P2.1 | TeleporterMessenger + Registry on C-Chain **and** L1 | `cast code` non-empty both chains; registry `latestVersion=1` | ✅ |
| P2.2 | Cash ERC-20 + ERC20TokenHome on C-Chain | 18-dec token (supply ≥ collateral) held by ewoq; home deployed | ✅ |
| P2.3 | NativeTokenRemote on L1, wired to Native Minter | remote deployed; `setEnabled(remote)`; `readAllowList`=Enabled | ✅ |
| P2.4 | ICM relayer running (tmux), bidirectional | quorum on both signing subnets; both listeners up | ✅ |
| P2.5 | Remote registered + fully collateralized | home `collateralNeeded` 1e26 → 0 after addCollateral | ✅ |
| P2.6 | **Gate** | fresh payee funded only by bridge pays L1 gas from it; debit == value+gasUsed·effGasPrice; minted Δ == cash-locked Δ; collateralized | ✅ |

## Phase 3 — Convert PoA → PoS and add a staked validator — ✅ COMPLETE

**Outcome (from brief):** a second validator active in **both** P-chain state and the L1 validator
set, and it got there via the **staking flow — not the conversion tx**; validator-set control moved
from the admin key to a StakingManager whose stake is the L1's native token. Detail: `docs/PHASE3.md`.

| ID | Requirement | Done-when | Status |
|----|-------------|-----------|--------|
| P3.1 | 2nd node tracks the L1 subnet (no disruption to node0) | node1 restarted onto the subnet via the tmpnet library (node0 never bounced); node1 healthy + synced on the L1 chain; L1 still producing | ✅ |
| P3.2 | StakingManager deployed + initialized (stake = native) | `NativeTokenStakingManager` + `ExampleRewardCalculator` deployed; `initialize` succeeds (`settings.manager == ValidatorManager`); `getChurnPeriodSeconds() ≤ minStakeDuration` asserted | ✅ |
| P3.3 | Validator-set control handed off PoA → PoS | `PoAManager.transferValidatorManagerOwnership(StakingManager)` → `ValidatorManager.owner == StakingManager`; the admin/PoAManager path now reverts (one-way, gated pre/post) | ✅ |
| P3.4 | Staker funded with **bridged native** | a dedicated staker key funded by bridging cash→native (`phase2/bridge.sh`); balance ≥ stake | ✅ |
| P3.5 | node1 registered through the full P-chain round trip | `initiateValidatorRegistration{value}` → subnet-signed `RegisterL1Validator` → `platform l1 register-validator` (`RegisterL1ValidatorTx`) → subnet-signed `L1ValidatorRegistration(registered=true)` → `completeValidatorRegistration` | ✅ |
| P3.6 | **Gate / Verification** | (a) P-chain `getCurrentValidators` = 2 incl. node1; (b) `getValidator` node1 Active (w20) + node0 Active (w100), `l1TotalWeight = 120`; (c) node1's StakingManager PoS-owner ≠ 0 (came via staking) while node0's == 0 (PoA-origin); (d) handoff proven (PoAManager path reverts); (e) L1 produces a block on demand and node1 stays in sync | ✅ |

**Gate:** After P3.6, stop and validate before Phase 4. ✅ validated → Phase 4.

## Phase 4 — Settle a cross-chain payment — ✅ COMPLETE

**Outcome (from brief):** a payer's account on the **C-Chain** pays a **different** account on the
**L1** — tokenized cash leaves the payer's C-Chain balance and arrives as the payee's **spendable
native** balance on the L1. **Done when:** balances on **both chains** prove the payment, end to end.
Implemented over the Phase-2 ICTT bridge (no new contracts, no re-genesis); demonstrated **both
directions** — the required forward payment **and** a smaller return (L1 native → C-Chain cash), which
also exercises redemption solvency. Scripts: `phase4/{verify,settle}.sh`; repeatable (fresh accounts
per run — verified over 3 consecutive runs).

| ID | Requirement | Done-when | Status |
|----|-------------|-----------|--------|
| P4.1 | Distinct **payer** on the C-Chain, holding cash | dedicated payer account (≠ payee, ≠ `ewoq`) funded with cash + C-Chain gas from ewoq; signs with its own key | ✅ |
| P4.2 | Distinct **payee** on the L1 | fresh L1 account (≠ payer) starting at 0 native | ✅ |
| P4.3 | Forward settlement (cash → native, C→L1) | payer's own key: `approve` + `ERC20TokenHome.send` → relayer → `NativeTokenRemote` mints native to the payee | ✅ |
| P4.4 | Payee's native is **spendable** | payee sends the return tx, paying its own L1 gas from the bridged native | ✅ |
| P4.5 | Return settlement (native → cash, L1→C), smaller | `NativeTokenRemote.send{value:RETURN}` (payee's key) → relayer → `ERC20TokenHome` releases cash to the payer; INITIAL > RETURN so the payee can afford it + gas | ✅ |
| P4.6 | **Gate** | balances on **both** chains: payer cash net = −(INITIAL−RETURN) **and** payee native ≈ INITIAL−RETURN (>0, minus gas); home cash-locked Δ = INITIAL−RETURN (net collateral backing the payee's native); `getTotalMinted` Δ = INITIAL (gross forward mint — burns aren't subtracted); `getIsCollateralized()` still true | ✅ |

**Gate:** ✅ passed → the **four-phase build is complete**. The both-ways settlement (wallets + both
balances, before/after) is captured in the `WRITEUP.md` runbook.
