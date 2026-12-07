---
session_id: fde4c942-27db-49e9-a36e-96a939cee351
topic: "E2E dogfood runs of the myspec pipeline"
feature: ""
mode: discovery
started: 2026-12-06 14:53
status: completed
auto_created: true
worktree: "dogfood-rubric"
---

# Session fde4c942 — E2E dogfood runs of the myspec pipeline

## Context
Auto-created on a Bash write that copied the pty driver from the session scratchpad into `<repo_root>/.claude/worktrees/dogfood-rubric/`. The work: end-to-end dogfood runs of the pipeline on the `jot` fixture.

## Log

| # | Action | File(s) | Result | Attempt | Type | Note |
|---|--------|---------|--------|---------|------|------|

## Insights

## Outcome
<!-- Fill on /myspec:session-complete -->
- **What worked**: Three full pipeline runs on a fictional Python project (`jot`): two arm-1 (develop) and one arm-2 (worktree). Each was driven interactively through a pyte pty, so it ran on the subscription login. Both features shipped in every run, and all Part A checks pass (100, 112 and 110 tests). Results are in `maintainer/research/e2e-dogfood-2026-12-05/` (PRs #606, #624).
- **Root cause**: Not a debugging session. Confirmed defects were filed as #600–#605 and #621–#623, verified by reproduction or by the plugin source.
- **Key insights**:
  - A single run is not enough: run 1's D3 looked like noise in run 2, and arm 2 then confirmed its mechanism in the source (re-review only under `--from-author`).
  - The overdue-boundary decision was made silently in all three runs.
  - AskUserQuestion rejects one-option questions (memory S001). The dogfood procedure is memory P008.

## Extraction Candidates
<!-- Fill on /myspec:session-complete -->

## Files touched
<!-- Appended by mark-code-changed.sh; this is how a skill recognises its own session -->
- `.claude/worktrees/dogfood-rubric/maintainer/research/e2e-dogfood-2026-12-05/driver/ptydrv.py`
