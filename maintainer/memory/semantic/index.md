---
type: semantic
updated: 2027-01-01
---

# Semantic Memory Index

> **Agent**: Scan "Hook" for topic matches. "Anchor" is the file that proves the fact — verify it before relying on a fact whose anchor is missing.

| ID | Hook | Anchor |
|----|------|--------|
| [S001](S001-askuserquestion-one-option-rejected.md) | AskUserQuestion one option, single-option question rejected, skipped gate | skills/feature-plan/SKILL.md |
| [S002](S002-zsh-unquoted-variable-not-split.md) | zsh word splitting, unquoted variable list, agent-written for loop, empty files, batch render | skills/init/SKILL.md |
| [S003](S003-plugin-list-json-banner.md) | claude plugin list --json, jq parse error, company license banner line | skills/skill-verify/SKILL.md |
| [S004](S004-rerun-on-live-transcript-select-by-key.md) | skill reruns script on own live transcript, row number drift, select by key, friction-scan --prompt | lib/friction-scan/scan.mjs |
| [S005](S005-fold-compare-cost-includes-judge.md) | fold-compare cost per run, judge cost included, subagent cost ratio inflated | scripts/evals/fold-compare.mjs |
| [S006](S006-precommit-shellcheck-newer-than-ci.md) | shellcheck local and CI disagree, pre-commit SC2337, CI SC2015 SC2317 SC2329, passes locally fails CI, commit blocked on old line | .githooks/pre-commit |
| [S008](S008-linux-env-string-128k-e2big.md) | E2BIG, Argument list too long on Linux CI only, large env var, long file list | lib/stop-gate/run.sh |
| [S009](S009-trend-flaky-list-is-mixed-only.md) | trend.jsonl flaky list, eval case stability over releases, failing case not listed | scripts/evals/compare.mjs |
| [S010](S010-macos-xargs-replace-255-bytes.md) | macOS xargs -I, command line cannot be assembled too long, parallel test suites did not run | --- |
| [S011](S011-memory-doctor-checks-main-checkout.md) | memory-doctor in a worktree, clean result for the wrong checkout, --root | lib/memory-doctor.mjs |
| [S012](S012-claude-p-is-unattended.md) | claude -p end-to-end hook test, CLAUDE_CODE_SESSION_ATTENDED, attended-only behavior, folder-trust prompt | lib/stop-gate/stamp.sh |
| [S013](S013-subagent-shell-tasks-in-stop-payload.md) | background_tasks in the Stop payload, subagent's background shell task, task killed or still running after the subagent ends | lib/stop-gate/stamp.sh |
| [S014](S014-macos-fs-watch-reports-new-directory.md) | fs.watch on macOS, event for the watched directory itself, new temp directory, watcher probe always succeeds | lib/tests/brainstorm-server/watch-report.cjs |
