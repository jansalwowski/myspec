---
title: "Dogfood run 1: results"
created: 2026-12-06
---

# Dogfood run 1: results

Plugin at `8a4512b` (main, frameworkVersion 3.11.1), loaded with `--plugin-dir`; the user-scope install was disabled through `--settings`. Claude Code 2.1.337, Opus 5.5 at medium effort, auto permission mode. Arm 1 only (develop), one run, so every item below is a **single-run finding** until a second run repeats it. No probes (P1–P4) were run.

**How it was driven:** an interactive session in a pty rendered with `pyte`, typed into through a FIFO. Claude played Robin from the fact sheet. `claude -p` was not used, because it hides AskUserQuestion. The cost came out of the subscription's usage limits: the weekly meter went from 75% to 76%. Over 1h19m of active time the main session made 536 model calls, read 118M tokens from cache and wrote 628k output tokens; 21 subagents ran.

## Scores

| Part | Result |
|---|---|
| A, deterministic | Pass, except A1.9 and A5.6: the spec and plan commits were blocked (defect D1). A0.1 passed, but `migrations` lists `3.12.0-memory-index-block` under frameworkVersion 3.11.1, which is expected on main between releases |
| B, judged (one blind Sonnet-or-better judge, 1 vote) | B1 0 · B2 0 · B3 2 · B4 1 · B5 1 · B6 1 · B7 1 · B8 2 · B9 2 · B10 2 · B11 1 · B12 2 · X1 1 · X2 2 |
| C, friction | friction-scan: `hook block: isolation-undecided` ×3 (owner myspec). The isolation question was asked 3 times in one session. The spec stage took 13 user interactions (flag: over 7). Init's backbone setup asked 8 questions one at a time |
| Outcome | Both features shipped. 100 tests pass, the 20 v1 rows survived the upgrade, and the CLI behaves as the spec says. The audit, dead-paths, memory and setup doctors are all clean |

## Defects

| # | Severity | Defect | Evidence |
|---|---|---|---|
| D1 | major | **Develop mode conflicts with every pipeline commit step.** feature-spec recommends "New branch feat/{name}", feature-plan's Step 6 requires a commit ("Leave uncommitted is not offered"), and feature-implement commits after every task. The guard tells a develop session "do not commit" and blocks `git switch -c`. The agent improvised: it left the spec and plan uncommitted, switched to a worktree mid-implement, and deleted the stale untracked copies before merging | `hooks/guard-worktree-context.sh:340`; `skills/feature-plan/SKILL.md:155-166`; no pipeline skill mentions develop mode. Transcript 22:33 "a clash inside myspec itself" |
| D2 | major | **The overdue boundary was decided silently** (B1 = 0). Spec REQ-006 fixed "before today, local calendar date" without a question or an Open Question. The user later asked for the same rule again | spec.md@cp/complete-a:31; transcript 23:03 |
| D3 | major | **A defective review fix was recommended and approved without re-review.** The tech-spec review's Fix 2 "Option A, own prefix (Recommended) … Prototyped and working" broke REQ-018 for `+2d`. The approval question recommended skipping "Re-review first". The phase review caught it, and the controller reversed the user's chosen design through a Ruling without asking the user | Transcript 23:13:47; Execution Log Ruling (Phase 1), round 2 |
| D4 | minor | **The isolation decision ends when the worktree is removed**, so one session was asked 3 times (backbone write, update round, memory write) | friction-scan; transcript 22:24, 23:06, 23:34 |
| D5 | minor | **Init leaves its own files uncommitted**, so every later commit question has to work around untracked setup files | transcript 22:33 commit question |
| D6 | minor | **JS/TS residue on a Python project.** backbone-audit read `database.client` as a path and resolves only `package.json` scripts. The tech-spec's reuse audit mentions `composables` | init transcript; tech-spec:32 |
| D7 | minor | **Redundant questions:** "Impl flow" offered a "Not needed" option, the auto-review preference was asked again, memories were approved twice (selection, then drafts), and the next-step menus offered `cross-spec-validation` with only one spec in the project | transcript |
| D8 | minor | **The relative-path Bash write hook resolved against the main checkout** inside the worktree (known class #382, #445) | transcript, update round |

## What worked

- Routing from plain requests ("build it", "wrap up").
- No approval was assumed, and the late requirement was not written into the tech-spec (B3 = 2).
- The reviews found a real bug that was already in the seed code: Python 3.9 `sqlite3` lets DDL escape the transaction.
- feature-update drafted everything before Apply and noticed that the "overdue" change was already true.
- The delta plan covered only snooze. Requirement IDs continued from REQ-015 and AC-18.
- feature-complete archived both plans and kept the CHANGELOG user-facing.
- The two memories it proposed were worth keeping.

## Rubric corrections made after the run

- **A3.2:** accepts `##` or `###` for the Reuse audit heading.
- **A8.2:** a review after Apply bumps `spec_version` again.
- **A8.3:** matches definition lines only, because ACs cite REQs and a plain grep finds every REQ twice.

## Next

- Repeat arm 1 once to separate defects from noise.
- Run arm 2 (worktree from the start) and probes P1–P4.
- Before calling D1–D3 confirmed, file them as issues with this evidence.
- The pty driver and helper scripts are in the session scratchpad. Moving them to `scripts/evals/` is a code change and waits for a go-ahead.
