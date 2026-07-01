# REVIEW.md — Adversarial Review of the FDE Take-Home

**Reviewer:** automated adversarial pass (Claude Code)
**Date:** 2026-07-01
**Method:** Cross-checked `README-TASK.md` (the brief) against the delivered docs (`WRITEUP.md`,
`docs/*`), the phase scripts/tooling (`phase1`–`phase4`, `tools/`, Go helpers), the git history
(28 commits), **and the actual live state of the running network** — I did not trust the docs; I
queried the P-Chain, the L1, and the C-Chain directly and re-derived the gate conditions. Live
evidence is in the Appendix.

---

## Verdict

**Score: 88 / 100.**

All four phases are **genuinely complete and verifiable on the live instance** — this is not a
paper deliverable. Every "Done when" in the brief is satisfied by on-chain state I reproduced
independently (see Appendix). The work shows real protocol depth: convert-first bootstrap,
precomputed-nonce deploys, ICTT native-minter bridging, a real PoA→PoS ownership handoff, and a
full two-leg Warp staking round trip with the P-Chain. The documentation is unusually candid
(`GOTCHAS.md`, `PROD-REFLECTION.md`) and the commit history is incremental and legible.

Points are deducted for **doc-hygiene defects that undercut trust** (a "verified" phase whose own
plan text still says "gate not yet run"; a recurring ewoq-vs-deployer identity inconsistency; stale
scope headers), **one verification script that does not actually verify** (`phase1/verify.sh` can
never fail), a **self-labeled STUB tool** behind a phase marked COMPLETE, and a **WRITEUP roughly
2× the brief's 1–2 page target**. None of these change the fact that the system works — but the
brief weights *communication* and *judgment* heavily, and these are exactly the places a reviewer
loses confidence.

---

## Scorecard (against the brief's own weighting)

The brief (`README-TASK.md` → Evaluation) weights, in order: (1) **Use of AI tooling**,
(2) **Problem-solving & judgment**, (3) **Communication**; with **protocol depth as a correctness
gate, not a primary weight**, and completeness explicitly *not* scored by goal count.

| Dimension (brief weight) | Score | Notes |
|---|---|---|
| **Correctness gate** (must pass) | **PASS** | All 4 done-whens reproduced live. No fabricated results found. |
| **1. Use of AI tooling** | 27 / 30 | Clean phase decomposition; explicit "verify vs rely" discipline; documented recovery from wrong assumptions (G2, G16). Transcript/commit trail supports it. |
| **2. Problem-solving & judgment** | 26 / 30 | Strong scoping under deadline, real debugging (G7/G7c/G17), requirement-challenging (churn cap, rewards-vs-peg). Small dings: phase1 gate that doesn't gate; leaving a STUB tool under a "COMPLETE" phase. |
| **3. Communication** | 25 / 30 | Excellent depth and honesty, but **WRITEUP ~2× the target length**, plus cross-doc inconsistencies and stale headers that a careful reader will catch. |
| **Presentation/hygiene** (implicit) | 10 / 10 → **10** | Left running and inspectable; runbooks per phase; tools/ observability; clean-ish git. |
| **Total** | **88 / 100** | |

---

## What I verified live (evidence, not claims)

| Brief "Done when" | Claim in docs | Live result | Verdict |
|---|---|---|---|
| P1: L1 live, 1 validator, admin controls set | blocks on demand; owner chain admin→PoAManager→VM | L1 43→44 on a tx; `PoAManager.owner = 0x09489ada…` (deployer); VM owned by StakingManager (post-P3) | ✅ (see note) |
| P2: L1 tx pays gas from bridged balance | fresh payee funded only by bridge pays gas; collateralized | `remote.getIsCollateralized() = true`; cash supply `1e28`; home locked `1.0000…e26` | ✅ |
| P3: 2nd validator active via staking, both P-Chain + VM | node0=100, node1=20, total=120; VM owner=StakingManager | P-Chain `getCurrentValidators`=2 (100/20); `l1TotalWeight=120`; `VM.owner=0xc85A…3627`=StakingManager | ✅ |
| P4: cross-chain settlement, balances prove it both chains | forward 10, return 4, net −6; stays collateralized | Post-settlement `getIsCollateralized=true`; locked cash `> initialReserveImbalance` (net collateral present) | ✅ |

**Note on P1 reproducibility:** the build is *cumulative on one chain*, so the live network now has
**2** validators — Phase 1's "exactly one validator" is no longer directly observable from current
state (it was true at the time and is documented). This is acceptable, but it interacts badly with
the `phase1/verify.sh` defect below.

---

## Findings, severity-ranked

### High — these cost trust even though the system works

1. **`phase1/verify.sh` does not assert anything — it can never fail.**
   Every criterion is `echo`'d or grepped with a trailing `|| true`; there is no `[ … ]`, `die`, or
   `exit 1` for the actual conditions (`phase1/verify.sh:16-32`). It would print "PASS" with **0
   validators, a stalled chain, or a broken ownership gate** — and, given the cumulative chain now
   has 2 validators, it would happily pass a state that violates P1's "exactly one." This is the one
   "gate" whose green result is meaningless. Ironic, because `phase2/verify.sh` and
   `phase4/verify.sh` are genuinely rigorous (they compute expected wei from live receipts and `die`
   on every mismatch). *Fix: assert `count==1`, `status==2`, `weight==100`, block advanced, and that
   the two revert selectors are actually present.*

2. **`docs/PHASE3.md` claims both "COMPLETE & VERIFIED / gate passed" (header) and "gate not yet
   run" / on-chain legs "unverified end-to-end" (plan body, ~lines 219/229).** A Results block was
   bolted on top of an un-updated plan. The live chain proves Phase 3 *did* succeed, so this is a
   doc-hygiene failure — but as written the doc contradicts itself on the single most important
   claim, which a reviewer reads as "did the verification actually happen?"

3. **`phase3/registerl1/` is self-labeled `STATUS: STUB … UNVERIFIED end-to-end` with an open
   `TODO(build): confirm which [ack signer] the running L1 accepts` (`main.go:19-22,341`)** while
   `REQUIREMENTS.md` marks Phase 3 ✅ COMPLETE. Again the live result vindicates the code (node1 is
   staked and Active), but shipping a "STUB/TODO" tool under a "COMPLETE" phase is the kind of gap
   that invites the question "what else is labeled done but isn't?"

### Medium — inconsistencies a careful reviewer will catch

4. **Recurring identity inconsistency: ewoq vs the dedicated deployer `0x09489ada…`.**
   `ARCHITECTURE.md`, `PHASE2.md`, `PROD-REFLECTION.md`, and the live chain agree the **dedicated
   deployer** holds the genesis native, is the Native-Minter admin, and owns PoAManager (I confirmed
   `PoAManager.owner = 0x09489ada…`). But `REQUIREMENTS.md` (P1.2/P1.6: "admin=ewoq", "PoAManager
   owner=ewoq") and `ROADMAP.md`'s decision log ("Native Minter admin = ewoq EOA") say **ewoq**.
   `GOTCHAS.md` reveals why (the decision was "pending confirmation / leaning to" and those two docs
   were written under the older assumption and never reconciled). ROADMAP even contradicts *itself*
   (address table = deployer; decision log = ewoq).

5. **Inconsistent aggregator URL and default `-ack-mode` across code/docs.**
   `phase3/registerl1/flags.go:71` defaults `-agg-url` to `…:8090/aggregate-signatures`, but
   `phase1/initl1/main.go:55` uses `…:8090/v1/signatureAggregator/aggregateSignatures` — two
   different routes for the same aggregator. And the README says "primary first" while the code/script
   default is `subnet` (`flags.go:72`, `register-validator.sh:14`). It works, but the documented
   behavior isn't the actual behavior.

6. **Stale scope headers throughout.** `ARCHITECTURE.md` ("Scope: Phases 0–2", build status stops at
   Phase 1) despite all four being done; `ROADMAP.md` header ("Phases 0–2 complete. Phases 3–4 next")
   contradicts its own body ("all four phases complete"); `GOTCHAS.md` header ("Phases 0–1") contains
   G12–G17. Also `ARCHITECTURE.md`'s decision list is misnumbered (1, 2, **6**, 3, 4, 5).

7. **WRITEUP length.** The brief targets **1–2 pages**; `WRITEUP.md` is ~18 KB / ~250 lines — closer
   to 4–5 pages. Content is good, but "leave enough time to write the writeup properly … it carries
   more weight than one more fix" implies *tight*, not exhaustive. The per-phase detail belongs in
   `docs/`; the WRITEUP should be the 2-page executive layer that points there.

### Low — nuances worth a sentence

8. `phase3/verify.sh:48` silently skips the strongest handoff proof (PoAManager path reverts) if
   `POA_ADDR`/`DEPLOYER_EVM` are unset — no `fail` set (the real gate ran at `handoff.sh` time).
9. `phase3`/`phase4` verify assert **hardcoded** expected values (weights 20/100/120; amounts) that
   are derived from the same hardcoded settings the scripts use — correct, but not an *independent*
   oracle. `120` should be derived, not asserted as a literal.
10. Near-identical but off-by-one Durango timestamps (`1719343601` vs `0x667B19F0`=`1719343600`) for
    two different fields (warp precompile vs genesis) — intentional, but worth a one-line note so it
    doesn't read as a typo.

---

## Missing details

- **A single top-level, current status line / index.** Truth is spread across 8 docs with
  conflicting headers. One authoritative "state of the build" table (phase → done? → live evidence →
  where verified) would eliminate every staleness finding above.
- **An independent Phase-1 re-verification path** given the cumulative chain. Because the chain moved
  on to 2 validators, there is no way to re-demonstrate "exactly one validator" without a fresh
  launch. Either snapshot the Phase-1 state, or note explicitly that Phase-1's gate is
  point-in-time and captured in git at commit `<hash>`.
- **A single-command, top-to-bottom reproduction** (`make all` / `run-all.sh`) that launches from
  clean and runs all four gates in order. The per-phase runbooks are good but assume prior phases are
  already up; a cold-start orchestration would be the real "instructions to restart any processes"
  the brief asks for.
- **Explicit peg accounting after rewards.** `PROD-REFLECTION.md` flags the rewards-vs-peg
  contradiction honestly, but there is no numeric statement of *current* circulating native vs locked
  cash to show the peg is still exact today (I saw `getTotalMinted=1.75e20` gross vs locked `~1e26` —
  a reconciliation line would close the loop).
- **CI/lint on the docs** to catch the "COMPLETE" vs "gate not yet run" contradiction mechanically.

---

## How it could have been done differently

- **Make every `verify.sh` a true gate.** The Phase-1 script should mirror Phase-2/4's discipline:
  assert, `die` on mismatch, and independently derive expected values. A "verify" that can't fail is
  worse than no verify, because it manufactures false confidence.
- **Deterministic addresses via CREATE2 instead of nonce-coupling.** The precomputed-nonce deploy
  (VM@0, ValidatorMessages@1, PoAManager@2) is clever but fragile — a single extra tx from the
  deployer shifts everything. CREATE2 with salts would decouple deploy order and remove the "fixed
  nonce order" tradeoff the WRITEUP itself flags.
- **One source of truth for identities.** Define deployer/ewoq/relayer/staker once (a table in
  `ARCHITECTURE.md`) and have every other doc reference it, so the ewoq-vs-deployer drift can't
  happen. Better: assert the identities in a script (`cast call owner()` == expected) so docs and
  chain can't diverge silently — I had to do exactly this to review it.
- **Ship the WRITEUP at target length**, pushing per-phase depth into `docs/` (which already exists
  and is excellent). Lead with the 3-role token narrative, the one architecture diagram, the four
  gate results, and the top 3 hardening items — 2 pages.
- **Resolve or explicitly ring-fence the STUB.** Either finish/verify `registerl1` and delete the
  STUB banner, or keep the banner and mark Phase 3 "complete via the verified path, tool X still
  labeled experimental" — don't let "COMPLETE" and "STUB/TODO" coexist unremarked.
- **Voting parity / real BFT.** node1 at weight 20 vs node0 at 100 (node0 holds ~83% and is
  reweight-frozen) is honestly disclosed, but a second delegation round trip to bring node1 toward
  parity would turn "PoS demonstrated" into "PoS meaningfully securing the set." Acknowledged as
  out-of-scope; still the highest-value next step for the *security* story specifically.

---

## Per-phase gate assessment vs the brief

- **Phase 1 — PASS (live).** L1 produces blocks on demand; admin→PoAManager→ValidatorManager control
  chain confirmed. *Caveat:* the verify script doesn't assert; cumulative chain now shows 2 validators.
- **Phase 2 — PASS (live).** Bridged ERC-20 is the native gas asset; collateralized; the gas-payment
  gate (`debit == value + gasUsed·effGasPrice`) is a genuine, receipt-derived proof.
- **Phase 3 — PASS (live).** Real ownership handoff to StakingManager; node1 joined via the staking
  round trip (PoS-owner ≠ 0), not the conversion tx; both P-Chain and contract agree (100/20/120).
  *Caveat:* doc/tool "verified vs stub" contradiction.
- **Phase 4 — PASS (live).** Both-direction settlement over the same rails; stays collateralized;
  re-runnable with fresh accounts. Strongest verify script of the four.

**Bottom line:** a working, defensible, end-to-end build with strong protocol depth and honest
self-critique — held back from the low-90s by verification/doc-hygiene inconsistencies that are
cheap to fix and disproportionately damaging to reviewer trust, plus an over-long writeup. Fix the
Phase-1 gate, reconcile the identity/scope inconsistencies, resolve the STUB-vs-COMPLETE tension,
and trim the WRITEUP, and this is a 93–95.

---

## Appendix — live commands run for this review

```
# P-Chain validator set (subnet)
platform.getCurrentValidators(subnetID) -> count=2
  node0 NodeID-ADFP… weight 100
  node1 NodeID-DVhC… weight 20

# L1 on-demand block production
block 43 -> 44 after a 1-wei self-send        # subnet-evm produces on demand

# ValidatorManager ownership (handoff)
ValidatorManager.owner() = 0xc85A0d0eD8d2c0bef4ada91ff1E6169CE0a33627   # == StakingManager
PoAManager.owner()       = 0x09489ada24899f74B5d9c37c348a4e5b2a6F4BC1   # dedicated deployer (not ewoq)
l1TotalWeight()          = 120

# ICTT collateral (L1 remote)
getIsCollateralized() = true
getTotalMinted()      = 1.75e20 (gross)

# C-Chain cash
totalSupply()             = 1e28
balanceOf(ERC20TokenHome) = 1.0000155e26 (locked)
```
