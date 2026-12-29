---
session_id: 4a7d96f2-afd7-49d0-afca-99ddcbe6a202
topic: "Doctor audit fixes and the v3.19.1 and v3.20.0 releases"
feature: ""
mode: implementation
started: 2026-12-29 01:13
status: completed
auto_created: true
worktree: "eval-skipped-fixture-siblings"
---

# Session 4a7d96f2 — Doctor audit fixes and the v3.19.1 and v3.20.0 releases

## Context
The session started as the v3.19.1 release. An eval script bug stopped it first (#937). A `/myspec:doctor` run followed, then its five fix PRs, and then the v3.20.0 release.

## Log

| # | Action | File(s) | Result | Attempt | Type | Note |
|---|--------|---------|--------|---------|------|------|

## Insights

## Outcome
- **What worked**: Released v3.19.1 and v3.20.0 from a detached worktree; the maintainer ran each atomic push of main and the tag. A tier 2 `/myspec:doctor` run was approved and merged as #940, #942, #943, #944 and #945, each after `/code-review`, fixes and green CI. v3.20.0 evidence: macOS check 94 of 94 suites (`stop-gate-run` passed only on its rerun alone), eval verdict no-change with all 45 Sonnet cases passing first time ($6.32), CI green on bdd9dcce, tag and origin/main on the same commit.
- **Root cause**: The first v3.19.1 eval check was blocked by an eval script bug: a skipped case also dropped the fixture that other cases build on (#937).
- **Key insights**:
  - The first `gh pr checkout` block in the worktree guard had 5 bypasses, found in review; reading `gh` in the guard's command walker closed them.
  - ShellCheck in CI again refused what the local version accepted (SC2015, memory S006).
  - A release notes draft said `/myspec:update` asks before it replaces a changed rule file. It does not; reading `skills/update/SKILL.md` caught it.
  - Not covered: `git symbolic-ref HEAD` and `git update-ref` are still not blocked in the main checkout. No eval measures the shortened rules directly.
  - Playbooks move to v3.21.0.

## Extraction Candidates
P018 (guard blocks in the walker), P019 (release note claims about update), S011 (memory doctor root).

## Files touched
<!-- Appended by mark-code-changed.sh; this is how a skill recognises its own session -->
- `.claude/worktrees/eval-skipped-fixture-siblings/scripts/evals/run.sh`
- `.claude/worktrees/eval-skipped-fixture-siblings/scripts/tests/eval-select.test.sh`
- `.claude/worktrees/maintainer-skill-steps/scripts/bump-version.sh`
- `.claude/worktrees/maintainer-skill-steps/scripts/tests/eval-release-check.test.sh`
- `.claude/worktrees/hook-gaps/hooks/require-isolation-decision.sh`
- `.claude/worktrees/hook-gaps/hooks/guard-worktree-context.sh`
- `.claude/worktrees/hook-gaps/hooks/guard-public-posts.sh`
- `.claude/worktrees/hook-gaps/lib/friction-scan/scan.mjs`
- `.claude/worktrees/hook-gaps/lib/upgrade-route.mjs`
- `.claude/worktrees/hook-gaps/scripts/install-git-hooks.sh`
- `.claude/worktrees/hook-gaps/hooks/tests/require-isolation-decision.test.sh`
- `.claude/worktrees/hook-gaps/lib/tests/upgrade-route.test.sh`
- `.claude/worktrees/memory-grooming/lib/memory-doctor.mjs`
- `.claude/worktrees/memory-grooming/lib/tests/memory-index.test.sh`
- `.claude/worktrees/memory-grooming/lib/housekeep.sh`
- `.claude/worktrees/memory-grooming/lib/tests/housekeep.test.sh`
- `.claude/worktrees/memory-grooming/lib/tests/memory-doctor.test.sh`
