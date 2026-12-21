---
session_id: f081f3c8-807f-4e61-9ca2-797b74b7f4a1
topic: "Hook and script speed work, v3.16.1 release"
feature: ""
mode: implementation
started: 2026-12-20 16:40
status: completed
auto_created: true
worktree: "perf"
---

# Session f081f3c8 — Hook and script speed work, v3.16.1 release

## Context
Auto-created on a Bash write in a subagent worktree (`<repo_root>/.claude/worktrees/perf`). The user asked for a speed and performance pass over the framework's hooks and scripts, then for the follow-up issues and a release.

## Log

| # | Action | File(s) | Result | Attempt | Type | Note |
|---|--------|---------|--------|---------|------|------|

## Insights

## Outcome
<!-- Fill on /myspec:session-complete -->
- **What worked**: Profiled the hooks and scripts, then fixed them in parallel subagent worktrees. 1 PR per issue, each through `/code-review` and green CI before merge. Merged: #747 memory-doctor, #751 hook process count, #752 branch-cleanup, #755 splitFlow (#753), #757 command-scan fast path (#750), #759 budget test stability (#754), #758 read-only Bash skips the status diff (#748, about 1.7 s to 170 ms per call). #756 verify-stamp reuse (#749) took 8 review rounds and merged after the release. Released v3.16.1 (eval check: no-change, Sonnet gate on). Filed #760 and #762.
- **Root cause**: The per-call hooks started too many processes (jq, git, awk) per tool call; on macOS each start costs time. The status diff ran on every Bash call, read-only ones included.
- **Key insights**:
  - CI pins ShellCheck 0.10 at info severity. It flags SC2015, SC2317 and SC2329, which the local 0.12 does not, so a locally clean PR failed CI twice.
  - Linux limits 1 environment string to 128 KiB (MAX_ARG_STRLEN), so a long file list in one env var gives E2BIG on Linux CI and works on macOS. Pass large lists in a file.
  - A `while` loop that folds `'> '` into `'>'` never ends on a CR or no-break space after `>`. Any normalising loop needs a "no change, stop" exit.
  - The release ran in the main checkout, and the guard hooks blocked `git pull --rebase` and `git push`. P006 already says to run `/release` in a detached worktree; following it would have saved 2 round trips.

## Extraction Candidates
<!-- Fill on /myspec:session-complete -->

## Files touched
<!-- Appended by mark-code-changed.sh; this is how a skill recognises its own session -->
- `.claude/worktrees/perf/src/a.js` (subagent a038dc185e125ef22, general-purpose)
- `.claude/worktrees/agent-ada37fa599b6b9502/lib/memory-files.mjs` (subagent ada37fa599b6b9502, general-purpose)
- `.claude/worktrees/agent-ada37fa599b6b9502/lib/memory-doctor.mjs` (subagent ada37fa599b6b9502, general-purpose)
- `.claude/worktrees/agent-ada37fa599b6b9502/lib/memory-files.orig.mjs` (subagent ada37fa599b6b9502, general-purpose)
- `.claude/worktrees/agent-ada37fa599b6b9502/lib/tests/memory-doctor.test.sh` (subagent ada37fa599b6b9502, general-purpose)
- `.claude/worktrees/perf/hooks/guard-public-posts.sh`
- `.claude/worktrees/perf/hooks/guard-worktree-context.sh`
- `.claude/worktrees/perf/hooks/mark-code-changed.sh`
- `.claude/worktrees/perf/hooks/no-absolute-paths.sh`
- `.claude/worktrees/perf/hooks/require-isolation-decision.sh`
- `.claude/worktrees/perf/hooks/require-reuse-audit.sh`
- `.claude/worktrees/perf/hooks/validate-frontmatter.sh`
- `.claude/worktrees/perf/hooks/verify-before-stop.sh`
- `.claude/worktrees/perf/lib/content-checks.sh`
- `.claude/worktrees/perf/lib/hook-core.sh`
- `.claude/worktrees/perf/lib/session-event.sh`
- `.claude/worktrees/perf/lib/tests/hook-core.test.sh`
- `.claude/worktrees/agent-a338beec551bd129f/lib/branch-cleanup.sh` (subagent a338beec551bd129f, general-purpose)
- `.claude/worktrees/agent-ada37fa599b6b9502/lib/memory-files.mjs`
- `.claude/worktrees/agent-a338beec551bd129f/lib/tests/branch-cleanup.test.sh` (subagent a338beec551bd129f, general-purpose)
- `.claude/worktrees/perf/lib/myspec-config.sh`
- `.claude/worktrees/agent-ada37fa599b6b9502/lib/tests/memory-doctor.test.sh`
- `.claude/worktrees/agent-a139a41c2ebc54b6e/lib/tests/memory-files-comments.test.sh` (subagent a139a41c2ebc54b6e, general-purpose)
- `.claude/worktrees/agent-a137f72295b0182c2/lib/tests/command-scan.test.sh` (subagent a137f72295b0182c2, general-purpose)
- `.claude/worktrees/agent-a139a41c2ebc54b6e/lib/tests/memory-doctor.test.sh` (subagent a139a41c2ebc54b6e, general-purpose)
- `.claude/worktrees/agent-a137f72295b0182c2/lib/command-scan.sh` (subagent a137f72295b0182c2, general-purpose)
- `.claude/worktrees/agent-ac20d8eab31d0a2c0/hooks/vbs-timed.sh` (subagent ac20d8eab31d0a2c0, general-purpose)
- `.claude/worktrees/agent-a139a41c2ebc54b6e/lib/memory-files.mjs` (subagent a139a41c2ebc54b6e, general-purpose)
- `.claude/worktrees/agent-aee27e06b4341fcb9/hooks/tests/mark-code-changed-status-diff.test.sh` (subagent aee27e06b4341fcb9, general-purpose)
- `.claude/worktrees/agent-a10a3ecbd23bf15c4/lib/stop-gate/stamp.sh` (subagent a10a3ecbd23bf15c4, general-purpose)
- `.claude/worktrees/agent-aee27e06b4341fcb9/hooks/mark-code-changed.sh` (subagent aee27e06b4341fcb9, general-purpose)
- `.claude/worktrees/agent-a10a3ecbd23bf15c4/lib/verify-suite.sh` (subagent a10a3ecbd23bf15c4, general-purpose)
- `.claude/worktrees/agent-a10a3ecbd23bf15c4/hooks/verify-before-stop.sh` (subagent a10a3ecbd23bf15c4, general-purpose)
- `.claude/worktrees/agent-ac20d8eab31d0a2c0/hooks/vbs-timed2.sh` (subagent ac20d8eab31d0a2c0, general-purpose)
- `.claude/worktrees/agent-a139a41c2ebc54b6e/lib/memory-files.mjs`
- `.claude/worktrees/agent-a139a41c2ebc54b6e/lib/tests/memory-files-comments.test.sh`
- `.claude/worktrees/agent-ac20d8eab31d0a2c0/hooks/verify-before-stop.sh` (subagent ac20d8eab31d0a2c0, general-purpose)
- `.claude/worktrees/agent-ac20d8eab31d0a2c0/lib/stop-gate/run.sh` (subagent ac20d8eab31d0a2c0, general-purpose)
- `.claude/worktrees/agent-a10a3ecbd23bf15c4/lib/tests/verify-suite.test.sh` (subagent a10a3ecbd23bf15c4, general-purpose)
- `.claude/worktrees/agent-ac20d8eab31d0a2c0/lib/tests/stop-gate-run.test.sh` (subagent ac20d8eab31d0a2c0, general-purpose)
- `.claude/worktrees/agent-ac20d8eab31d0a2c0/hooks/tests/verify-before-stop-timeout.test.sh` (subagent ac20d8eab31d0a2c0, general-purpose)
- `.claude/worktrees/agent-a10a3ecbd23bf15c4/hooks/tests/verify-before-stop-stamp.test.sh` (subagent a10a3ecbd23bf15c4, general-purpose)
- `.claude/worktrees/agent-a137f72295b0182c2/lib/bash-write-targets.sh` (subagent a137f72295b0182c2, general-purpose)
- `.claude/worktrees/agent-a137f72295b0182c2/hooks/guard-worktree-context.sh` (subagent a137f72295b0182c2, general-purpose)
- `.claude/worktrees/agent-a137f72295b0182c2/lib/tests/command-scan.test.sh`
- `.claude/worktrees/agent-ac20d8eab31d0a2c0/lib/tests/stop-gate-run.test.sh`
- `.claude/worktrees/agent-a10a3ecbd23bf15c4/lib/tests/stop-gate-stamp.test.sh` (subagent a10a3ecbd23bf15c4, general-purpose)
- `.claude/worktrees/agent-aee27e06b4341fcb9/hooks/mark-code-changed.sh`
- `.claude/worktrees/agent-aee27e06b4341fcb9/hooks/tests/mark-code-changed-status-diff.test.sh`
- `.claude/worktrees/agent-a10a3ecbd23bf15c4/lib/session-event.sh` (subagent a10a3ecbd23bf15c4, general-purpose)
- `.claude/worktrees/agent-a10a3ecbd23bf15c4/lib/stop-gate/arm.sh` (subagent a10a3ecbd23bf15c4, general-purpose)
- `.claude/worktrees/agent-a10a3ecbd23bf15c4/hooks/tests/verify-before-stop-implement-marker.test.sh` (subagent a10a3ecbd23bf15c4, general-purpose)
- `.claude/worktrees/agent-a10a3ecbd23bf15c4/lib/stop-gate/run.sh` (subagent a10a3ecbd23bf15c4, general-purpose)
- `.claude/worktrees/agent-a10a3ecbd23bf15c4/lib/stop-gate/stamp.sh`
- `.claude/worktrees/agent-a10a3ecbd23bf15c4/lib/tests/stop-gate-stamp.test.sh`
- `.claude/worktrees/agent-a10a3ecbd23bf15c4/hooks/tests/verify-before-stop-stamp.test.sh`
- `.claude/worktrees/agent-a10a3ecbd23bf15c4/hooks/verify-before-stop.sh`
