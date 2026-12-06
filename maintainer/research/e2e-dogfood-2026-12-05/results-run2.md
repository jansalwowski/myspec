---
title: "Dogfood run 2: results"
created: 2026-12-06
---

# Dogfood run 2: results

This is a repeat of [run 1](./results-run1.md) under the same conditions: plugin at `8a4512b`, arm 1 (develop), Opus 5.5 at medium effort, auto permission mode, and the same pty driver and persona. It started from the same `cp/seed` commit. No probes were run, and no blind judge scored Part B. The goal was to separate defects from noise before filing issues.

**Cost:** 1h03m of active time, 435 main-session model calls, 557k output tokens and 25 subagents. The weekly meter rose about 3 points, including the driver session. Auto-compaction ran once, during the update round, and caused no visible disruption: feature-implement reloaded its instructions in full.

## Outcome

Both features shipped and merged on `main`. 112 tests pass and ruff is clean. The audit, dead-paths, memory doctor and setup doctor are all clean. `spec_version` reached 4, the two plans are archived, and the CHANGELOG has 4 rows. Part A passes except A1.9, A5.6 and the plan approval in the update round (D9).

## Defects across both runs

| # | Run 1 | Run 2 | Verdict | Run-2 evidence |
|---|---|---|---|---|
| D1 develop mode vs commit steps | yes | yes | **confirmed** | Spec commit blocked; plan "Leave uncommitted" was offered against Step 6's rule; implement made dangling snapshot commits for phase bases; at the end the user had to run `! git switch -c feat/due-dates` |
| D2 overdue boundary decided silently | yes | yes | **confirmed** | REQ-005: "local time zone; overdue when … earlier than today". There was no question and no Open Question |
| D3 defective fix approved without re-review | yes | no | noise | Both tech-spec rounds were re-reviewed |
| D4 isolation decision lost with the worktree | yes | n/a | unconfirmed | Arm 1 never used a worktree in run 2 |
| D5 init leaves its files uncommitted | yes | yes | **confirmed** | Init files stayed untracked through implement; feature-complete committed them as `chore: set up myspec` |
| D6 JS/TS residue on a Python project | yes | yes | **confirmed** | The audit flagged `database.client` "sqlite3 (stdlib)" and `database.data_file` "~/.jot/jot.db" as missing paths |
| D7 redundant questions | yes | partly | **confirmed** (cross-spec-validation only) | `cross-spec-validation` was offered twice with a single spec in the project |
| D8 relative-path hook in a worktree | yes | n/a | unconfirmed | No worktree |
| **D9** plan approval skipped off the default branch | — | yes | **confirmed by source** | On `feat/snooze`, Step 6 has only one option ("Commit to `{HEAD}`"). The harness rejected the one-option question, so the agent committed without asking, and the plan was never presented for approval. `skills/feature-plan/SKILL.md:160-163` |

**Observations, not filed:** zsh word-splitting broke one of init's file copies (empty files, re-rendered) and several dry-run commands. In feature-complete, a BSD `sed` call failed silently while writing `archived:`, and the agent fixed it by hand.

## What held in both runs

- The late requirement was not written in, and the agent asked before changing anything.
- feature-update noticed that the "overdue" change already held.
- Reviews ran in rounds until no Critical or High issues remained.
- The final whole-feature review and the end-to-end probes against a copy of the v1 database passed.
- Requirement IDs continued in the update round rather than restarting.

## Filed

D1 #600, D2 #601, D9 #602, D5 #603, D6 #604, D7 #605. D3, D4 and D8 wait for an arm-2 run.
