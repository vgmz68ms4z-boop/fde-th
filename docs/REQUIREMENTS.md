# REQUIREMENTS — Phase 0 & Phase 1

> Phases 0–2 done. Phase 2 detail (plan + review + results) is in `docs/PHASE2.md`. Phases 3–4
> next. Source of truth for the goal: `~/README-TASK.md`.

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
| P1.2 | L1 genesis authored (subnet-evm) | Genesis JSON with chainId, feeConfig, ewoq alloc, `contractNativeMinterConfig` (admin=ewoq), `warpConfig` (quorum 67) |
| P1.3 | Subnet created on P-chain via platform-cli | subnetID returned |
| P1.4 | Node tracks the subnet | `track-subnets=<subnetID>` set; node restarted and tracking |
| P1.5 | L1 chain created | blockchainID returned; L1 RPC live and producing blocks |
| P1.6 | Validator-manager contracts deployed on L1 | `ValidatorManager` + `PoAManager(owner=ewoq)` deployed; manager `initialize`d with admin=PoAManager |
| P1.7 | Subnet converted to L1 with one validator | `ConvertSubnetToL1Tx` accepted; single validator registered on P-chain |
| P1.8 | On-chain validator set initialized | `initializeValidatorSet` succeeds using the conversion warp message (aggregated via signature-aggregator) |
| P1.9 | **Verification** | (a) L1 block height increasing; (b) exactly one validator in *both* P-chain state and `ValidatorManager.getValidator`; (c) an owner-gated PoAManager action succeeds from ewoq and reverts from a non-owner |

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
