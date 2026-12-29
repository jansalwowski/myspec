---
session_id: 2c91d9e0-22cf-477f-a0f1-1c30ffb3cf23
topic: "Pipeline comparison on a small and a large project"
feature: ""
mode: implementation
started: 2026-12-21 23:16
status: completed
auto_created: true
worktree: "pipeline-vs-plain"
---

# Session 2c91d9e0 — Pipeline comparison on a small and a large project

## Context
Auto-created on a Bash write: `D=maintainer/research/pipeline-vs-plain-2026-12-21; mkdir -p maintainer/research/pipeline-vs-plain-2026-12-21/{seed/jot,`. Compared myspec with a plain request, first on a small project (#793), then on paperless-ngx, and fixed what the runs showed.

## Log

| # | Action | File(s) | Result | Attempt | Type | Note |
|---|--------|---------|--------|---------|------|------|

## Insights

## Outcome

**What worked**: the same request run as a plain prompt, with `feature-quick` and with the full pipeline, scored with hidden tests, blind reviews and repeated defects. Results: `maintainer/research/pipeline-vs-plain-2026-12-21/` and `maintainer/research/large-project-2026-12-23/results.md`.

**Merged in the last part**: #901 (large project), #903 (`feature-quick` accepts an optional API field), #917 (`feature-complete` without a remote, turn cap of `trigger-memory-optimize`), #918 (`feature-quick` run again), #921 (`$0` in a skill, lint rule `ARG-SUBST`).

**Root causes**:
- `feature-quick` handed over because its rule excluded every change to an API that others use.
- `feature-complete` listed the PR option without a check for `origin`.
- `trigger-memory-optimize` failed on Haiku because of its cap of 2 turns.
- Claude Code replaces `$0` in a SKILL.md with the argument of the call.

**Key insights**:
- One run per cell shows cost and large problems, not which way is better.
- A session with auto permissions can change the computer. Settings are not a wall.

## Extraction Candidates

E002 is new. P008 and P017 were updated.

## Files touched
<!-- Appended by mark-code-changed.sh; this is how a skill recognises its own session -->
- `.claude/worktrees/pipeline-vs-plain/maintainer/research/pipeline-vs-plain-2026-12-21/seed/jot/__init__.py`
- `.claude/worktrees/pipeline-vs-plain/maintainer/research/pipeline-vs-plain-2026-12-21/seed/jot/models.py`
- `.claude/worktrees/pipeline-vs-plain/maintainer/research/pipeline-vs-plain-2026-12-21/seed/jot/db.py`
- `.claude/worktrees/pipeline-vs-plain/maintainer/research/pipeline-vs-plain-2026-12-21/seed/jot/cli.py`
- `.claude/worktrees/pipeline-vs-plain/maintainer/research/pipeline-vs-plain-2026-12-21/seed/tests/conftest.py`
- `.claude/worktrees/pipeline-vs-plain/maintainer/research/pipeline-vs-plain-2026-12-21/seed/tests/test_db.py`
- `.claude/worktrees/pipeline-vs-plain/maintainer/research/pipeline-vs-plain-2026-12-21/seed/tests/test_cli.py`
- `.claude/worktrees/pipeline-vs-plain/maintainer/research/pipeline-vs-plain-2026-12-21/hidden_tests/conftest.py`
- `.claude/worktrees/pipeline-vs-plain/maintainer/research/pipeline-vs-plain-2026-12-21/hidden_tests/helpers.py`
- `.claude/worktrees/pipeline-vs-plain/maintainer/research/pipeline-vs-plain-2026-12-21/hidden_tests/test_small_undone.py`
- `.claude/worktrees/pipeline-vs-plain/maintainer/research/pipeline-vs-plain-2026-12-21/hidden_tests/test_small_duplicates.py`
- `.claude/worktrees/pipeline-vs-plain/maintainer/research/pipeline-vs-plain-2026-12-21/hidden_tests/test_medium_due_dates.py`
- `.claude/worktrees/pipeline-vs-plain/maintainer/research/pipeline-vs-plain-2026-12-21/hidden_tests/test_followup_snooze.py`
- `.claude/worktrees/pipeline-vs-plain/maintainer/research/pipeline-vs-plain-2026-12-21/harness/maintainer/research/pipeline-vs-plain-2026-12-21/harness/common.py`
- `.claude/worktrees/pipeline-vs-plain/maintainer/research/pipeline-vs-plain-2026-12-21/harness/maintainer/research/pipeline-vs-plain-2026-12-21/harness/hook.py`
- `.claude/worktrees/pipeline-vs-plain/maintainer/research/pipeline-vs-plain-2026-12-21/harness/maintainer/research/pipeline-vs-plain-2026-12-21/harness/bench.py`
- `.claude/worktrees/pipeline-vs-plain/maintainer/research/pipeline-vs-plain-2026-12-21/harness/maintainer/research/pipeline-vs-plain-2026-12-21/harness/measure.py`
- `.claude/worktrees/pipeline-vs-plain/maintainer/research/pipeline-vs-plain-2026-12-21/harness/maintainer/research/pipeline-vs-plain-2026-12-21/harness/score.sh`
- `.claude/worktrees/pipeline-vs-plain/maintainer/research/pipeline-vs-plain-2026-12-21/harness/common.py`
- `.claude/worktrees/pipeline-vs-plain/maintainer/research/pipeline-vs-plain-2026-12-21/harness/bench.py`
- `.claude/worktrees/pipeline-vs-plain/maintainer/research/pipeline-vs-plain-2026-12-21/harness/review.py`
- `.claude/worktrees/pipeline-vs-plain/maintainer/research/pipeline-vs-plain-2026-12-21/harness/batch.sh`
- `.claude/worktrees/pipeline-vs-plain/maintainer/research/pipeline-vs-plain-2026-12-21/harness/score_all.py`
- `.claude/worktrees/pipeline-vs-plain/maintainer/research/pipeline-vs-plain-2026-12-21/harness/hook.py`
- `.claude/worktrees/pipeline-vs-plain/tests/é.py` (subagent a2f02a56fa59e8023, general-purpose)
- `.claude/worktrees/pipeline-vs-plain/jot/é.py` (subagent a2f02a56fa59e8023, general-purpose)
- `.claude/worktrees/pipeline-vs-plain/hooks/require-isolation-decision.sh`
- `.claude/worktrees/pipeline-vs-plain/hooks/zz-mut.sh`
- `.claude/worktrees/pipeline-vs-plain/hooks/zz-m1.sh`
- `.claude/worktrees/pipeline-vs-plain/hooks/zz-m2.sh`
- `.claude/worktrees/pipeline-vs-plain/lib/tests/session-event-tsv.test.sh`
- `.claude/worktrees/pipeline-vs-plain/lib/tests/set-isolation.test.sh`
- `.claude/worktrees/pipeline-vs-plain/lib/tests/feature-status-audit.test.sh`
- `.claude/worktrees/pipeline-vs-plain/evals/trigger-feature-quick/fixture.sh`
- `.claude/worktrees/pipeline-vs-plain/evals/autopilot-new-feature/fixture.sh`
- `.claude/worktrees/pipeline-vs-plain/rx.js` (subagent a111f34b601eca006, general-purpose)
- `.claude/worktrees/pipeline-vs-plain/q.sh`
- `.claude/worktrees/pipeline-vs-plain/f.py`
- `.claude/worktrees/pipeline-vs-plain/maintainer/research/large-project-2026-12-23/harness/score.py`
- `.claude/worktrees/pipeline-vs-plain/maintainer/research/large-project-2026-12-23/harness/review.py`
- `.claude/worktrees/pipeline-vs-plain/dev/plan.py`
- `.claude/worktrees/pipeline-vs-plain/maintainer/research/large-project-2026-12-23/harness/t.py`
- `.claude/worktrees/pipeline-vs-plain/maintainer/research/large-project-2026-12-23/harness/measure_lines.py`
- `.claude/worktrees/pipeline-vs-plain/maintainer/research/large-project-2026-12-23/harness/bench.py`
- `.claude/worktrees/pipeline-vs-plain/maintainer/research/large-project-2026-12-23/harness/measure.py`
- `.claude/worktrees/pipeline-vs-plain/maintainer/research/large-project-2026-12-23/harness/common.py`
- `.claude/worktrees/pipeline-vs-plain/maintainer/research/large-project-2026-12-23/hidden_tests/probe_manual_workflow.py`
- `.claude/worktrees/pipeline-vs-plain/maintainer/research/large-project-2026-12-23/web/steps.mjs`
- `.claude/worktrees/pipeline-vs-plain/evals/feature-implement-isolation-ask/fixture.sh`
- `.claude/worktrees/pipeline-vs-plain/evals/feature-implement-resume-committed-task/fixture.sh`
- `.claude/worktrees/pipeline-vs-plain/evals/feature-implement-resume-dirty-unrelated/fixture.sh`
- `.claude/worktrees/pipeline-vs-plain/evals/feature-implement-resume-plan-edited/fixture.sh`
- `.claude/worktrees/pipeline-vs-plain/evals/feature-implement-worktree-answer/fixture.sh`
- `.claude/worktrees/pipeline-vs-plain/evals/feature-plan-self-check/fixture.sh`
- `.claude/worktrees/pipeline-vs-plain/evals/spec-review-autopilot-question/fixture.sh`
- `.claude/worktrees/pipeline-vs-plain/evals/spec-review-builder-questions/fixture.sh`
- `.claude/worktrees/pipeline-vs-plain/evals/update-literal-aidir/fixture.sh`
- `.claude/worktrees/pipeline-vs-plain/evals/update-write-refused/fixture.sh`
- `.claude/worktrees/pipeline-vs-plain/hooks/guard-worktree-context.sh`
- `.claude/worktrees/pipeline-vs-plain/hooks/tests/guard-worktree-context.test.sh`
- `.claude/worktrees/pipeline-vs-plain/hooks/tests/require-isolation-decision.test.sh`
- `.claude/worktrees/pipeline-vs-plain/lib/git-state.sh`
- `.claude/worktrees/pipeline-vs-plain/lib/implement-state.sh`
- `.claude/worktrees/pipeline-vs-plain/lib/session-event.sh`
- `.claude/worktrees/pipeline-vs-plain/lib/set-isolation.sh`
- `.claude/worktrees/pipeline-vs-plain/lib/setup-doctor.mjs`
- `.claude/worktrees/pipeline-vs-plain/lib/tests/git-state.test.sh`
- `.claude/worktrees/pipeline-vs-plain/lib/tests/implement-state.test.sh`
- `.claude/worktrees/pipeline-vs-plain/lib/tests/setup-doctor.test.sh`
- `.claude/worktrees/pipeline-vs-plain/lib/tests/work-isolation-split.test.sh`
- `.claude/worktrees/pipeline-vs-plain/nodeids.py`
- `.claude/worktrees/pipeline-vs-plain/e.py`
- `.claude/worktrees/quick-large-project/maintainer/research/large-project-2026-12-23/harness/bench.py`
- `.claude/worktrees/quick-large-project/maintainer/research/large-project-2026-12-23/hidden_tests/probe-markdown-notes.spec.ts`
- `.claude/worktrees/quick-large-project/maintainer/research/large-project-2026-12-23/harness/common.py`
- `.claude/worktrees/quick-large-project/scripts/tests/lint-skills.test.sh`
- `.claude/worktrees/quick-large-project/scripts/lint-skills.mjs`
