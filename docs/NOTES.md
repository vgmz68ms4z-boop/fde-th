# NOTES — FDE Take-Home Key Facts

> Living reference for our work. Source of truth: `~/README-TASK.md`. Keep this file updated as we learn things.

## The objective (one sentence)
Build a local Avalanche L1 where **one ERC-20 (tokenized cash) plays three roles**: the L1's **native gas token**, the **staking token** securing validators, and the **settlement instrument** moved cross-chain. Then demonstrate a cross-chain payment end to end.

## Window & logistics
- **Window:** Started 2026-06-30 07:42 UTC → closes **2026-07-02 07:42 UTC** (48h from first connection). Login banner shows authoritative deadline.
- **Access details issued:** 2026-06-29 15:25 UTC. Host: `54.197.35.194`, user `candidate`.
- **Extensions:** available on request — reply to the delivery email thread. Questions/infra problems → same thread (US business hours, best effort otherwise). Time lost to infra issues is credited back.
- **Submission:** ensure `~/work/WRITEUP.md` is current + all work committed, then reply to the email. Instance snapshotted shortly after window closes.
- **Everything on the instance is recorded** (terminal sessions, shell history, git history, `~/.claude` transcripts) and reviewed. Do AI-assisted work *here*, not on a local machine — unseen work can't count.

## Environment
- **Working dir:** `~/work` (git-initialized; commit incrementally — history is reviewed).
- **Permitted repos (pre-built, pinned):** `/opt/fde/repos` — copy what you need into `~/work`, modify freely.
  - `avalanchego` — node + `tmpnet`/`tmpnetctl` local-network tooling (already compiled).
  - `icm-services` — relayer + signature aggregator. **ICM/ICTT contracts ship inside it** under `icm-contracts/` (validator-manager, token home/remote). Relayer + sig-aggregator binaries pre-built too.
  - `platform-cli` — P-Chain ops (subnet creation, L1 conversion, validator registration).
- **Toolchain on PATH:** go 1.25.8, forge/cast/anvil 1.7.1 (Foundry — contracts build with this), node v24.16.0, jq 1.7. Also: rg, fd, fzf, bat, tig, tree, htop, yq, docker (**rootless**), nvim/vim, tmux.
- **Claude Code** preinstalled + authenticated.

## Constraints
- **NOT permitted:** `avalanche-cli` or any turnkey L1-launch tool (not installed). Genesis, L1 conversion, and validator manager must be configured **directly**. No hosted/managed services to bypass the local-network requirement.
- Challenging a flawed requirement is *in scope* — document reasoning and proceed with a defensible decision.

## The four phases (in order — each has one "done when")
1. **PoA L1, one validator.** Local Avalanche net → create subnet → convert to L1 → launch with a **single validator under Proof-of-Authority** (validator set controlled by an admin-held key via the validator manager, not by stake).
   - *Done when:* L1 live, producing blocks, exactly one validator; can show the admin key controls the validator set.
2. **C-Chain ERC-20 becomes native gas token.** Deploy tokenized-cash ERC-20 on C-Chain → bridge to L1 so it *is* the native gas asset. Native gas token is minted by a contract the L1 genesis trusts as **native minter**; connecting a C-Chain ERC-20 to that minter is an **ICTT** problem — *home* contract on C-Chain, *remote* contract on L1, message-relaying service between.
   - *Done when:* an L1 tx demonstrably pays its gas from a bridged token balance.
3. **Convert PoA → PoS, add a staked validator.** Hand validator-set control from admin key to a **StakingManager** whose stake is the L1's **native token** (the same bridged ERC-20 that pays gas). Bring up a **second node**, register it *through* the StakingManager: deposit stake, initiate registration, complete full round trip with P-Chain both directions.
   - *Done when:* second validator active in **both** P-Chain state and L1 validator set, and it got there via the staking flow — **not** the conversion tx.
   - *Why phase 2 before 3:* stake is the native token. The phase-1 validator was registered directly on P-Chain by the conversion tx and never touched staking machinery — PoS is only demonstrated by a validator joining through the StakingManager.
4. **Settle a cross-chain payment.** Payer account on C-Chain pays a *different* account on the L1 — tokenized cash leaves payer's C-Chain balance, arrives as payee's spendable native balance on L1.
   - *Done when:* balances on both chains prove the payment end to end.

> If a phase blocks: document it, reduce scope, continue. Partial results with clear reasoning are acceptable.

## Deliverables
1. **The implementation** — left running/inspectable, with instructions to restart processes.
2. **`~/work/WRITEUP.md`** (target 1–2 pages): what was built + how components fit; key decisions/tradeoffs (esp. gas-token mechanism + PoA→PoS conversion — how validator-set control moved admin→StakingManager, how the P-Chain staking round trip works); what works/doesn't and why; a **runbook** (minimal reproduce sequence incl. settlement demo); next steps with more time.
3. **Git history in `~/work`** — commit incrementally.

## Evaluation (in order of weight)
1. **Use of AI tooling** — problem decomposition, prompt quality, judgment of when to verify vs rely on output, recovery from incorrect output.
2. **Problem-solving & judgment** — scoping under deadline, debugging under ambiguity, recognizing sufficiency, challenging requirements where warranted.
3. **Communication** — writeup + commit history; making a complex build legible to an absent reviewer.
- Protocol depth = correctness gate, not a primary weight. Completeness not scored by goal count. Followed by an interview: live walkthrough + how to evolve/harden toward production (architectural judgment + ecosystem depth assessed there).

## Key mental model / glossary
- **ICTT (Interchain Token Transfer):** home contract (source chain) + remote contract (dest chain) + relayer. The bridging mechanism for phase 2/4.
- **ICM (Interchain Messaging):** underlying cross-chain message layer; needs relayer + signature aggregator.
- **Native minter:** precompile/contract the L1 genesis trusts to mint native gas. The ICTT remote on the L1 must be wired to it.
- **Validator Manager:** contract controlling the L1 validator set. PoA = admin key controls it; PoS = StakingManager controls it (stake = native ERC-20).
- **Round trip with P-Chain:** validator registration messages flow L1 ↔ P-Chain in both directions to add a validator to P-Chain state.

## Open questions / TODO (update as we go)
- [ ] Confirm exact native-minter precompile config in genesis (`contractNativeMinterConfig`).
- [ ] Identify which StakingManager/ValidatorManager contract versions ship in `icm-contracts/`.
- [ ] Decide: run relayer + sig-aggregator as binaries vs docker compose.
- [ ] Map `platform-cli` commands for subnet create / L1 convert / validator register.
