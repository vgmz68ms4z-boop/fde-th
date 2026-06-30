# CLAUDE.md — FDE Take-Home Working Agreement

Project context and the four-phase plan live in `~/work/docs/NOTES.md` (a **static** snapshot — treat as a fixed source, do not edit). Full brief: `~/README-TASK.md`. The living working reference is the rest of `~/work/docs` (see below) — keep those files current as work progresses.

## HARD CONSTRAINTS
- Use **only** the repos in `/opt/fde/repos`, at their **current pinned versions only**. Do not upgrade, re-pin, or pull external sources.
- **No `avalanche-cli`** or any turnkey/managed L1-launch tool. Configure genesis, L1 conversion, and the validator manager directly.

## RULES
- **Verify before running.** Check all command syntax and contract APIs against the pinned sources in `/opt/fde/repos` before executing — do not rely on memory.
- **Explain reasoning and cite file paths.** When proposing or making changes, reference the exact source files. **Ask before large or irreversible changes.**
- **Long-running processes go in `tmux` sessions** (nodes, relayer, sig-aggregator, etc.) so they survive and stay inspectable.
- **`~/work` is a git repo — commit incrementally.** History is reviewed.
- **Docs live in `~/work/docs` — keep them current as work progresses:**
  - `NOTES.md` — **static** key-facts snapshot; do not edit.
  - `ARCHITECTURE.md` — verified component/version map and design decisions.
  - `ROADMAP.md` — detailed roadmap, progress, outcomes, and test results.
  - `REQUIREMENTS.md` — detailed requirements + done-when for each development phase.
  - `GOTCHAS.md` — non-obvious issues hit and how they were resolved (symptom → cause → fix).
  - Read project docs from `~/work/docs` as the working reference.
- **`WRITEUP.md` deliverable lives at `~/work/WRITEUP.md`** (not `docs/`), per the brief's
  required submission path (`~/README-TASK.md` → Deliverables). Decisions/tradeoffs are drafted
  in `docs/ARCHITECTURE.md` and surfaced into `~/work/WRITEUP.md` for submission.
