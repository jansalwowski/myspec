---
session_id: 2233f19c-e552-40d3-8d86-c7c7d9eee678
topic: "Reuse the verify suite per check at the stop gate (#949)"
feature: ""
mode: implementation
started: 2026-12-29 13:42
status: completed
auto_created: true
worktree: "stop-gate-partial-reuse"
---

# Session 2233f19c — Reuse the verify suite per check at the stop gate (#949)

## Context
A friction report about repeated stop gate blocks led to #949 and #950. This session built and merged the fix for #949, with a code review before the merge.

## Log

| # | Action | File(s) | Result | Attempt | Type | Note |
|---|--------|---------|--------|---------|------|------|

## Insights

## Outcome
**What worked**: the stop gate now reuses a verify-suite run per check. When only docs under the aiDir changed since the run, it runs the checks whose `paths` match and reuses the rest. Merged as PR #951 (8ca45497), closes #949. All CI suites passed on the final head. The symptom was reproduced on 3.19.1 in a throwaway repository (a doc edit reran all 3 required checks) and gone on the fixed branch (only the docs check ran).

**Root cause**: `stamp_covers` accepted or refused the verify stamp as a whole. One changed doc matching one check's `paths` voided it for every check, so slow checks ran again under the 120 s cap.

**Key insights**:

- A review of the first version found three ways it could skip a check that had to run. All three were fixed before the merge, with tests: a rerun check that rewrites code, settings that change between two reads, and a doc git ignores.
- When a check is left out, prove that nothing it reads changed, and look again after the other checks ran: they can write files too.
- The shell test suites could not run in this session: a hook of the project it was started from refused them. They ran in CI only, and the same cases ran locally in throwaway repositories.
- CI does not start on a PR that conflicts with its base: `gh pr checks` says "no checks reported" and exits 1.

## Extraction Candidates
<!-- Fill on /myspec:session-complete -->

## Files touched
<!-- Appended by mark-code-changed.sh; this is how a skill recognises its own session -->
- `.claude/worktrees/stop-gate-partial-reuse/hooks/tests/verify-before-stop-stamp.test.sh`
- `.claude/worktrees/stop-gate-partial-reuse/lib/stop-gate/stamp.sh`
- `.claude/worktrees/stop-gate-partial-reuse/lib/stop-gate/run.sh`
- `.claude/worktrees/stop-gate-partial-reuse/lib/tests/stop-gate-run.test.sh`
