---
session_id: 771ef522-c43d-4ffa-a324-17902d7d88c8
topic: "Follow-ups from the SDD framework comparison (#798), v3.18.0 release"
feature: ""
mode: implementation
started: 2026-12-22 00:30
status: completed
auto_created: true
worktree: "auto-review-once"
---

# Session 771ef522 — Follow-ups from the SDD framework comparison (#798), v3.18.0 release

## Context
The user asked for a comparison of myspec with other spec-driven frameworks. The findings became issues under tracker #798. This session then worked through them one by one, each in its own worktree with a PR, a review and green CI.

## Log

| # | Action | File(s) | Result | Attempt | Type | Note |
|---|--------|---------|--------|---------|------|------|

## Insights

## Outcome
- **What worked**: One worktree and one PR per issue, with `/code-review medium` before each merge. After v3.17.0: #885 (#807), #888 (#797), #894 (#808), #896 (#794), #897 (#857), #898 (#746) and #900. Released v3.18.0: the eval check gave no-change on Sonnet, all CI jobs passed, and the notes are on the release page. After the release: #907 fixed three eval prompts.
- **Root cause**: `visual-questions-auto` failed in the release check because its prompt said "don't write any files yet", and Visual Buddy needs a temporary screen file. The plugin was not the cause: v3.17.0 and v3.18.0 both passed 2 of 8.
- **Key insights**:
  - A limit in an eval prompt can make a case fail, or pass, for the wrong reason (P017).
  - The release again ran in the main checkout, and the maintainer had to push by hand (P006).
  - The macOS CI job got no runner twice and passed on the third start. "Cancelled" with 0 steps means that no test ran.
  - `xargs -I` on macOS stops at 255 bytes and runs nothing (S010).

## Extraction Candidates
- P017 (new), S010 (new), P006 (updated)

## Files touched
<!-- Appended by mark-code-changed.sh; this is how a skill recognises its own session -->
- `.claude/worktrees/auto-review-once/evals/feature-tech-spec-review-answer-yes/fixture.sh`
- `.claude/worktrees/auto-review-once/evals/feature-tech-spec-review-answer-no/fixture.sh`
- `.claude/worktrees/next-step-menus/evals/feature-update-starts-review/fixture.sh`
- `.claude/worktrees/next-step-menus/evals/feature-update-stop-after/fixture.sh`
- `.claude/worktrees/commit-once/evals/feature-implement-chosen-worktree/fixture.sh`
- `.claude/worktrees/commit-once/evals/feature-implement-other-suffix-branch/fixture.sh`
- `.claude/worktrees/one-phase-review/build_near.sh`
- `.claude/worktrees/review-requirements/evals/feature-implement-fix-blockers/fixture.sh`
- `.claude/worktrees/review-requirements/evals/feature-implement-one-phase-stale-review/fixture.sh`
- `.claude/worktrees/check-before-memory/evals/session-complete-proposes-check/fixture.sh`
- `.claude/worktrees/spec-coverage-check/lib/spec-coverage.mjs`
- `.claude/worktrees/spec-coverage-check/lib/tests/spec-coverage.test.sh`
- `.claude/worktrees/resume-dirty-plan/evals/feature-implement-resume-committed-task/fixture.sh`
- `.claude/worktrees/resume-dirty-plan/evals/feature-implement-resume-plan-edited/fixture.sh`
