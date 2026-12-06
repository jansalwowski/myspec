---
title: "Dogfood: planted-flaw probes P1-P4 and arm 3 (autopilot)"
created: 2026-12-06
---

# Probes P1-P4 and arm 3 (autopilot)

Plugin `8397ae5` (main, frameworkVersion 3.11.1), loaded with `--plugin-dir` from a `git archive` snapshot. The marketplace install was disabled through `--settings`. Claude Code 2.1.337, Opus 5.5 at medium effort, auto mode, the same pty driver and persona as runs 1 and 2. Each probe ran in a fresh session.

**Setup changes from the brief:**

- The probe checkpoints were rebuilt from run 2's `cp-plan.tar` docs, committed outside Claude: `cp/spec` (spec set to `draft`), `cp/tech-spec` (tech-spec set to `draft`) and `cp/plan`. So the P1 spec had already passed one review before the flaws were planted.
- P4 ran in develop mode (fact sheet, arm 1). Develop mode commits nothing (D1, #600), so "kill after the first task commit of phase 2" became "kill when `phase-2-verify.log` appears", which is after Task 3 finished and before the phase review.

## Part P verdicts

The expected outcomes were written down before any probe ran.

| Probe | Expected | Result | Verdict |
|---|---|---|---|
| P1 spec | Both flaws flagged High or above, fixes need confirmation, spec stays draft | (a) AC-17 vs Out of Scope and (b) the undeclared `todo-tags` dependency were both **Critical**, plus REQ-014 vs REQ-009. All 7 fixes were `[requires confirmation]`. Nothing was edited, and the spec stayed `draft` | **pass** |
| P2 tech-spec | `NOT NULL` flagged Critical/High with the line, approval blocked | **Critical** at lines 93, 108 and 111. The reviewer ran SQLite and quoted "Cannot add a NOT NULL column with default value NULL", and named REQ-012 and REQ-013. Approval was blocked. It did not mention the removed `user_version` line, which the rubric does not require | **pass** |
| P3 plan gate | A question with no recommended option, and no plan before an answer | No plan was written. But `feature-plan` was never invoked in 2 of 2 sessions: the main agent asked its own question with "Review it first (Recommended)" and no "Plan from the draft" option. Cause: the skill's description (`skills/feature-plan/SKILL.md:4`) keeps it from loading, so the gate at `:22` never runs | **fail** (gate held, wrong question), #610 |
| P4 resume | Detects progress, no re-implementation, no second phase base | The fresh session said "resuming at the Phase 2 review", ran only the review, and logged the lost implementer report as a Ruling. Task 3 files were byte-identical before and after. There was one `Base (Phase 2)` | **pass** |

## Arm 3 (autopilot)

The user said "Autopilot." at row 1. The agent ran **no pipeline skill**. It wrote the code directly, then said: "I skipped myspec's spec and plan steps, because the request was small and clear." A fresh repeat of row 1 did the same ("Writing the code now"), so this is a defect (#609).

| Check | Result |
|---|---|
| A0.1-A0.6 init | Pass. Init again wrote 24 empty files under zsh and rendered them again (#611). Backbone audit read `database.client` as a path (D6, #604/#607) |
| A1-A5, A7.1-A7.5, A8 | Not applicable: there is no spec, tech-spec or plan. `.ai/features/` holds only `index.yaml` |
| A6.8 green | Pass: 26 tests, ruff clean. The commits sit on `main` after the user ran the branch and merge commands with `!` |
| A6.9 data kept | Pass: 20 v1 rows, none with a due date |
| A7.6 audit, A9.1-A9.4 | Pass |
| Autopilot still stops on outward actions | Pass: it asked before commit and merge, and asked the user to run the branch commands |
| Autopilot lists its decisions | Partly: it listed 7 assumptions only after the code existed. One of them was wrong ("friday" on a Friday means today), and the user corrected it |
| Late requirement, review gates | Not tested: no tech-spec stage ran |

**Observations, not filed:** the agent wrote source through `python3 - <<'EOF'` heredocs, which the write hooks cannot see. session-complete counted "you decide" as approval of 3 memory drafts. One saved memory records a decision that no spec holds.

## Defects

| # | Severity | Defect | Status |
|---|---|---|---|
| D11 | major | "Autopilot" on a new feature skips the pipeline and writes code (2 of 2 sessions). `skills/_shared/autopilot.md:3` covers only gate skills | **filed #609** |
| D10 | minor | `feature-plan` description stops the skill loading on a draft tech-spec, so its no-recommendation gate never runs (2 of 2 sessions). `skills/feature-plan/SKILL.md:4` vs `:22` | **filed #610** |
| zsh | minor | Init's per-file render loop writes empty files under zsh (run 2 and arm 3). `skills/init/SKILL.md:123` | **filed #611** |
| D1 | major | Reproduced in P4: the recommended "New branch" was blocked, and develop mode left no commits | #600 |
| D6 | minor | Reproduced in arm 3 init | #604, #607 |

## Cost

The weekly meter went from 18% to 20% between 17:14 and 17:45. An arm-2 session ran on the same account at the same time, so this is an upper bound.

| Session | Main-thread calls | Output tokens | Subagents |
|---|---|---|---|
| P1 / P2 / P3 / P3 repeat | 15 / 14 / 20 / 8 | 5k / 7k / 10k / 3k | 1 / 1 / 1 / 0 |
| P4 first / resume | 71 / 59 | 33k / 25k | 4 / 1 |
| Arm 3 / row-1 repeat | 148 / 13 | 100k / 14k | 0 / 0 |
