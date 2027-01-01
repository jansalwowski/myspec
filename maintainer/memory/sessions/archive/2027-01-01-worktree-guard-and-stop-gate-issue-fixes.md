---
session_id: 5a886019-8d1d-4efa-8ea4-54e0805192f7
topic: "Worktree guard and stop gate issue fixes"
feature: ""
mode: implementation
started: 2026-12-31 13:20
status: completed
auto_created: true
worktree: "fix-978"
---

# Session 5a886019 — auto:tests

## Context
Auto-created on first code edit at `.claude/worktrees/fix-978/hooks/tests/mark-code-changed-status-diff.test.sh`. Refine topic, feature, and mode as the work crystallizes.

## Log

| # | Action | File(s) | Result | Attempt | Type | Note |
|---|--------|---------|--------|---------|------|------|

## Insights

## Outcome
**What worked**: Fixed and merged, one issue at a time: #978 (PR #994), #977 (PR #996), #987 (PR #1002), #988 (PR #1005), #999 (PR #1012), #1000 and #1001 (PR #1016), #1018 (PR #1019). The lessons went into the `fix-issue` skill (PR #1021). Each bug was reproduced before its fix, and CI was green on the head that was merged.

**Root cause** (the worktree guard issues):
- #999: the guard forgot a directory that the command creates as soon as a pipe followed in the same `&&` chain.
- #1018: the scan cuts a word at a substitution. `$( )` leaves its `$` on the word, a backtick left nothing, so the `cd` read as `cd` to `$HOME`. The command after `git -C $( )` was cut off from its git.

**Key insights**:
- The first #999 design tracked state across the command and let commands run in the main checkout. A narrow list of understood forms replaced it (E005).
- The independent review found a real defect in both guard changes that loosened or moved verdicts, after the author's own tests and comparisons had passed.
- bash 5.2 reads `&` in the replacement of `${x//a/b}` as the matched text: tests that passed on the Mac failed on Linux (P015, updated).
- Still open, by choice: one lone backtick in a comment above the command, and a second substitution in another git option. #981 proposes to remove this prediction.

## Extraction Candidates
<!-- Fill on /myspec:session-complete -->

## Files touched
<!-- Appended by mark-code-changed.sh; this is how a skill recognises its own session -->
- `.claude/worktrees/fix-978/hooks/tests/mark-code-changed-status-diff.test.sh`
- `.claude/worktrees/fix-978/lib/tests/bash-write-targets.test.sh`
- `.claude/worktrees/fix-978/lib/bash-write-targets.sh`
- `.claude/worktrees/fix-978/hooks/mark-code-changed.sh`
- `.claude/worktrees/fix-978/lib/stop-gate/run.sh`
- `.claude/worktrees/fix-977/lib/tests/status-diff.test.sh`
- `.claude/worktrees/fix-977/lib/status-diff.sh`
- `.claude/worktrees/fix-977/hooks/tests/mark-code-changed-status-diff.test.sh`
- `.claude/worktrees/fix-987/hooks/require-isolation-decision.sh`
- `.claude/worktrees/fix-987/lib/set-isolation.sh`
- `.claude/worktrees/fix-999/hooks/guard-worktree-context.sh`
- `.claude/worktrees/fix-999/lib/hook-core.sh`
- `.claude/worktrees/fix-999/lib/bash-write-targets.sh`
- `.claude/worktrees/fix-999/hooks/tests/guard-worktree-context.test.sh`
- `.claude/worktrees/fix-999/lib/tests/bash-write-targets.test.sh`
- `.claude/worktrees/fix-999/hooks/tests/guard-worktree-context.test.sh` (subagent a103217f0a389eb3a, general-purpose)
- `.claude/worktrees/fix-1000/hooks/guard-worktree-context.sh`
- `.claude/worktrees/fix-1000/hooks/tests/guard-worktree-context.test.sh`
- `.claude/worktrees/fix-1018/hooks/tests/guard-worktree-context.test.sh`
- `.claude/worktrees/fix-1018/hooks/guard-worktree-context.sh`
