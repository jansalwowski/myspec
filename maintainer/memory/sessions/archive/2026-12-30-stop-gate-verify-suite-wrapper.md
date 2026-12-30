---
session_id: 5a886019-8d1d-4efa-8ea4-54e0805192f7
topic: "Stop gate accepts a project's verify:suite wrapper"
feature: ""
mode: implementation
started: 2026-12-30 16:04
status: completed
auto_created: true
worktree: "fix-972"
---

# Session 5a886019 — Stop gate accepts a project's verify:suite wrapper

## Context
Issue #972: a stop beside the session's own background suite still blocked when a project script wraps it. This session fixed, reviewed and merged it.

## Log

| # | Action | File(s) | Result | Attempt | Type | Note |
|---|--------|---------|--------|---------|------|------|

## Insights

## Outcome
- **What worked**: `suite_own_background` (`lib/stop-gate/stamp.sh`) also accepts `verify:suite` as a whole word; every other condition stays. PR #974, merged as `a70dc12e`, closes #972. Not released yet; it should ship with #958.
- **Root cause**: the pattern matched only the word `verify-suite.sh`, so a stop beside a project's own wrapper (`pnpm verify:suite 2>&1 | tail -22`) still blocked.
- **Verified**: the new pass case failed before the change (152 passed, 2 failed) and passes after it (156 passed, 0 failed). CI was green on `c11e4add`, the merged head.
- **Key insights**:
  - Live payloads (`claude -p`, Claude Code 2.1.358): the main session's Stop lists the background shell task of a background subagent, also after that subagent ended; the task's end resumes the subagent. A subagent's foreground command is not listed. A foreground subagent's background task is killed when the subagent ends.
  - The first version of R17 said that every subagent's background suite is killed, from one probe with a foreground subagent. The independent review disproved it with two more probes.
  - `docs/stop-gate.md` and `hooks/tests/verify-before-stop-stamp.test.sh` were edited too. Python scripts made all edits, against the rule in `work-isolation.md`. The event log holds only the last of them (16:04: the doc and `stamp.sh`); the earlier writes to the test, `stamp.sh` and the doc are not in it. Cause not checked.
- **Not verified**: the behavior in an interactive (attended) session. A command with no space before `>` or `&&` after the name still blocks.

## Extraction Candidates
<!-- Fill on /myspec:session-complete -->

## Files touched
<!-- Appended by mark-code-changed.sh; this is how a skill recognises its own session -->
- `.claude/worktrees/fix-972/lib/stop-gate/stamp.sh`
