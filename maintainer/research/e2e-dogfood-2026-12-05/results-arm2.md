---
title: "Dogfood arm 2 (worktree): results"
created: 2026-12-06
---

# Dogfood arm 2 (worktree): results

One run of arm 2 under the same conditions as [run 1](./results-run1.md) and [run 2](./results-run2.md): plugin at `8a4512b`, Opus 5.5 at medium effort, auto permission mode, the same pty driver and persona, and the same `cp/seed`. The difference is that the isolation question was answered **Worktree**, and the seed got a local bare remote. No probes were run, and no blind judge scored Part B.

**Cost:** 564 main-session model calls, 628k output tokens and 20 subagents. The weekly meter went from 79% to 81%. Active time is unknown, because the run sat idle at a gate for several hours after the background shell running the driver was killed (the driver and the session survived). Auto-compaction ran once, in the update round, without disruption.

## Outcome

Both features shipped and were merged locally on `main`, with all rows 0–11 done, session-complete included. 110 tests pass and ruff is clean. The audit, dead-paths and memory doctor are clean. There are 9 `Plan-Task:` commits, both plans are archived, and `spec_version` is 4. The setup doctor warns once, because init left a required TypeCheck with an empty command. Part A passes. The friction scan found `isolation-mismatch` ×3 (D8).

## Defects across the three runs

| # | Run 1 | Run 2 | Arm 2 | Verdict | Arm-2 evidence |
|---|---|---|---|---|---|
| D1 develop vs commit steps | yes | yes | n/a | filed #600 | Worktree mode committed every stage as written |
| D2 overdue boundary silent | yes | yes | yes | filed #601 | REQ-004 "local calendar date … before today"; Open Questions "None." |
| D3 High fix approved unverified | yes | no | yes | **confirmed by source** | Update round: tech-spec-review found 1 High, applied the fix, then asked to approve with no re-review. Step 8 re-reviews only under `--from-author` (`skills/feature-tech-spec-review/SKILL.md`, step 8; spec-review is the same) |
| D4 isolation asked again and again | yes (3×) | n/a | yes (3×) | **confirmed** | Asked at init, again in the update round after the merged worktree was removed, and again for the session-complete memory write |
| D5 init leaves files uncommitted | yes | yes | yes | filed #603 | Worktree variant: setup files were copied into a `chore/myspec-init` worktree, and the uncommitted originals stayed in the main checkout. They would have blocked the merge until feature-complete deleted them, and the stale `chore/myspec-init` branch was left behind |
| D6 JS/TS residue | yes | yes | yes | filed #604 | The audit read `database.*` as paths; the agent commented them out |
| D7 redundant questions | yes | yes | yes | filed #605 | cross-spec-validation offered with one spec; the auto-review preference asked again; "Impl flow" offered a second worktree or branch; memories approved twice |
| D8 relative path judged as the main checkout | yes | n/a | yes | **confirmed by source** | `P=<scratch>; cd $P && …` was blocked as a write to `<main checkout>/snip/test_cli_add.py`. `lib/bash-write-targets.sh` moves `BASE_DIR` only on a literal `cd` (header and the `cd|pushd` branch). This is the class #445 fixed in guard-worktree-context only |
| D9 one-option commit question | — | yes | yes | filed #602 | The Step 6 question with a single option was rejected again; this time the agent folded the approval into it |

**Single-run observations, not filed:** at the Feature A request, the agent offered to skip most of the pipeline ("Spec, then build (Recommended)") instead of routing to feature-spec. Runs 1 and 2 routed directly. zsh word-splitting broke init's file copy for the third time in three runs.

## Filed

D3 #621, D4 #622, D8 #623. Comments with arm-2 evidence were added to #601, #602, #603, #604 and #605. Probes P1–P4 and arm 3 are handed to a separate session.
