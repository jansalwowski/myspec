---
type: procedural
updated: 2027-01-01
---

# Procedural Memory Index

> **Agent**: Scan "Hook" for keyword matches against the task or error. Load the full memory file on a match — it carries the Not-For scope and the procedure.

| ID | Hook | Anchor |
|----|------|--------|
| [P001](P001-branch-work-in-own-worktree.md) | shared main checkout, branch switch, merge, push, parallel sessions | --- |
| [P002](P002-no-git-stash-in-worktrees.md) | git stash shared across worktrees, revert check, fails-with-fix-reverted | --- |
| [P003](P003-parallel-agents-file-ownership.md) | parallel subagents, worktrees, merge conflicts, file ownership, stacked branches, EnterWorktree while background agents run, subagent Bash refused, message to a running agent | --- |
| [P004](P004-stacked-pr-merge.md) | stacked PRs, merge order, retarget base, delete-branch closed child | maintainer/conventions.md |
| [P005](P005-review-fixes-land-on-their-pr.md) | review fixes on stacked PRs, partial stack release, backport | --- |
| [P006](P006-release-from-worktree.md) | release, tag, push to main blocked by hooks, detached worktree | --- |
| [P007](P007-eval-ab-needs-15-runs.md) | eval regression or fix claim, run count, noise, keep traces | --- |
| [P008](P008-dogfood-pipeline-end-to-end.md) | dogfood, end-to-end pipeline run, simulated user, local plugin, cost, filing defects, benchmark session installs programs, Homebrew, shared Redis | --- |
| [P009](P009-merge-with-full-sha-and-gh-api.md) | gh pr merge match-head-commit error, gh pr edit fails, PR body update, merge in this repo | --- |
| [P010](P010-ci-claim-needs-job-log.md) | CI does not run tests, missing CI coverage claim, filing a CI issue | lib/tests/brainstorm-server.test.sh |
| [P011](P011-near-miss-eval-needs-positive-grader.md) | near-miss eval case, skill must not trigger, grader passes on empty run | evals/nearmiss-skill-verify-pr/graders/read-the-diff.md |
| [P012](P012-jsonl-fixtures-with-jq.md) | transcript JSONL fixture, zsh echo, escaped newline, zero events, false no-repro | lib/tests/friction-scan.test.sh |
| [P013](P013-fold-pair-before-subagent-pr.md) | issue asks for subagents, Agent dispatch in a skill, fold pair, inline vs subagent cost | evals/README.md |
| [P014](P014-ok-check-reads-value-first.md) | bash test helper ok, $? after command substitution in description, check always passes, mutation check | lib/tests/worktree-before-remove.test.sh |
| [P015](P015-placeholder-substitution-bash52.md) | bash 5.2 patsub_replacement, ${var//pat/$rep}, printf %q, ampersand in path runs as code, bash 3.2 portability, literal & in a test fixture, test passes on the Mac and fails on Linux CI, docker bash:5.2 | lib/worktree-before-remove.sh |
| [P016](P016-cleanup-on-every-exit-path.md) | cleanup tied to a pause or user answer, teardown, final milestone skips pause, fix/stop answers, resumed session, review finds missed exit paths | skills/feature-implement/probe-gate.md |
| [P017](P017-eval-prompt-must-not-forbid-the-behavior.md) | eval prompt wording, max_turns cap, trigger case fails on Haiku, don't write any files, case fails or passes for the wrong reason, single-run baseline, read traces before blaming the plugin | evals/visual-questions-auto/prompt.md |
| [P018](P018-guard-block-in-the-command-walker.md) | guard hook blocks a CLI subcommand, bypass, global flags before the verb, alias, wrapper, gh pr checkout | hooks/guard-worktree-context.sh |
| [P019](P019-release-note-update-claims.md) | release notes, Upgrading section, what update does to project files, overwrite, marker-merge, pinned | skills/update/SKILL.md |
| [P020](P020-timing-failure-compare-with-main.md) | local test suite fails on a timing assertion, loaded machine, parallel sessions, flaky or real, CI green | --- |
| [P021](P021-sync-main-into-orchestration-branch.md) | sync main into a feature branch, orchestration over skills, playbook graph, clean merge but broken edges, new skill options and hand-offs | skills/playbook/references/run.md |
| [P022](P022-trust-hash-covers-every-input.md) | trust hash, confirm before first run, prompt injection in a project file, seen check, what the person confirms | lib/playbook-state.mjs |
| [P023](P023-probe-every-harness-variant.md) | claim about Claude Code behavior in docs, live probe, foreground vs background subagent, one probe generalised | --- |
| [P024](P024-clean-before-cutting-a-group-key.md) | group key for errors, truncate to N characters, path length, same error split into rows, fixtures with equal lengths | lib/friction-scan/scan.mjs |
| [P025](P025-count-waits-in-lock-tests.md) | flaky lock or wait test, stubbed sleep, wall-clock limit in a test, endless wait, full disk | lib/tests/stop-gate-run.test.sh |
| [P026](P026-count-process-starts.md) | slow bash suite, hook or fixture on a Mac, speed-up claim, wall time on a loaded machine, process starts, CPU time | hooks/tests/hook-exec-count.test.sh |
| [P027](P027-failure-report-rules-out-dead-process.md) | diagnostic output for a flaky test, failure report, event late or missing, stalled or dead process, simulate each cause | lib/tests/brainstorm-server/watch-report.cjs |
