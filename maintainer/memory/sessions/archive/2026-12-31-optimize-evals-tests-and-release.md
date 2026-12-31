---
session_id: cb9cb1a4-c2ce-454c-a408-f5829dbb0faa
topic: "Optimize evals, tests and the release"
feature: ""
mode: implementation
started: 2026-12-31 12:41
status: completed
auto_created: true
worktree: "eval-fixture-spawns"
---

# Session cb9cb1a4 — auto:_fixtures

## Context
Deep dive into evals, tests and the release: make them faster, remove what is redundant, and file breaking changes for v4.

## Log

| # | Action | File(s) | Result | Attempt | Type | Note |
|---|--------|---------|--------|---------|------|------|

## Insights

## Outcome
**What worked**: Seven PRs in small steps, each with the same checks before and after: #985, #990, #991, #992, #993, #995 and #997 are merged. Fewer process starts in fixtures, suites and hooks; one suite runner that remembers macOS passes; fewer report-only eval cases; and a release gate that judges a release on its own results. Breaking changes became v4 issues #980 to #984.

**Root cause**: Release time went to eval cases that cannot change the verdict, to runs of the old version for comparison, and to process starts that cost 25 to 50 ms each on the Mac.

**Key insights**:
- Most of the gate's complexity only decided whether an old result was still comparable. Removing the comparison removed the problem.
- A replay of the recorded releases came first, and the maintainer approved the rule after seeing it.
- The code review of #997 found that broken cases could pass with `--runs 1`. It was fixed before the merge.
- Not tested with a real model: the run of the old version after a blocked release.

## Extraction Candidates
<!-- Fill on /myspec:session-complete -->

## Files touched
<!-- Appended by mark-code-changed.sh; this is how a skill recognises its own session -->
- `.claude/worktrees/eval-fixture-spawns/evals/_fixtures/lib.sh`
- `.claude/worktrees/agent-a82d400af8b649f7e/lib/tests/command-scan.test.sh` (subagent a82d400af8b649f7e, general-purpose)
- `.claude/worktrees/agent-a82d400af8b649f7e/lib/tests/bash-write-targets.test.sh` (subagent a82d400af8b649f7e, general-purpose)
- `.claude/worktrees/agent-a8909e5357a6a1a1b/hooks/tests/guard-worktree-context.test.sh` (subagent a8909e5357a6a1a1b, general-purpose)
- `.claude/worktrees/agent-ab26959af0bf24bd3/.eval-results/run.old.sh` (subagent ab26959af0bf24bd3, general-purpose)
- `.claude/worktrees/agent-ab26959af0bf24bd3/.eval-results/run.new.sh` (subagent ab26959af0bf24bd3, general-purpose)
- `.claude/worktrees/agent-ab26959af0bf24bd3/.eval-results/replay.sh` (subagent ab26959af0bf24bd3, general-purpose)
- `.claude/worktrees/agent-a8909e5357a6a1a1b/lib/tests/session-event-tsv.test.sh` (subagent a8909e5357a6a1a1b, general-purpose)
- `.claude/worktrees/agent-a8909e5357a6a1a1b/scripts/evals/calibrate.mjs` (subagent a8909e5357a6a1a1b, general-purpose)
- `.claude/worktrees/agent-a8909e5357a6a1a1b/scripts/tests/eval-compare.test.sh` (subagent a8909e5357a6a1a1b, general-purpose)
- `.claude/worktrees/agent-ab26959af0bf24bd3/scripts/evals/release-check.sh` (subagent ab26959af0bf24bd3, general-purpose)
- `.claude/worktrees/agent-a8909e5357a6a1a1b/lib/tests/json-read.test.sh` (subagent a8909e5357a6a1a1b, general-purpose)
- `.claude/worktrees/agent-a82d400af8b649f7e/lib/command-scan.sh` (subagent a82d400af8b649f7e, general-purpose)
- `.claude/worktrees/agent-ab26959af0bf24bd3/.eval-results/est.mjs` (subagent ab26959af0bf24bd3, general-purpose)
- `.claude/worktrees/agent-a8909e5357a6a1a1b/scripts/run-suites.sh` (subagent a8909e5357a6a1a1b, general-purpose)
- `.claude/worktrees/agent-a8909e5357a6a1a1b/scripts/macos-check.sh` (subagent a8909e5357a6a1a1b, general-purpose)
- `.claude/worktrees/agent-a8909e5357a6a1a1b/scripts/tests/run-suites.test.sh` (subagent a8909e5357a6a1a1b, general-purpose)
- `.claude/worktrees/agent-a8909e5357a6a1a1b/scripts/tests/macos-check.test.sh` (subagent a8909e5357a6a1a1b, general-purpose)
- `.claude/worktrees/agent-ab26959af0bf24bd3/.eval-results/sim/scripts/evals/run.sh` (subagent ab26959af0bf24bd3, general-purpose)
- `.claude/worktrees/agent-ab26959af0bf24bd3/.eval-results/sim/scripts/evals/release-check.sh` (subagent ab26959af0bf24bd3, general-purpose)
- `.claude/worktrees/agent-a82d400af8b649f7e/lib/tests/stop-gate-report.test.sh` (subagent a82d400af8b649f7e, general-purpose)
- `.claude/worktrees/agent-a82d400af8b649f7e/lib/tests/hook-core.test.sh` (subagent a82d400af8b649f7e, general-purpose)
- `.claude/worktrees/agent-a82d400af8b649f7e/hooks/tests/hook-exec-count.test.sh` (subagent a82d400af8b649f7e, general-purpose)
