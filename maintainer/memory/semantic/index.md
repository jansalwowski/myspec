---
type: semantic
updated: 2026-12-19
---

# Semantic Memory Index

> **Agent**: Scan "Hook" for topic matches. "Anchor" is the file that proves the fact — verify it before relying on a fact whose anchor is missing.

| ID | Hook | Anchor |
|----|------|--------|
| [S001](S001-askuserquestion-one-option-rejected.md) | AskUserQuestion one option, single-option question rejected, skipped gate | skills/feature-plan/SKILL.md |
| [S002](S002-zsh-unquoted-variable-not-split.md) | zsh word splitting, unquoted variable list, agent-written for loop, empty files, batch render | skills/init/SKILL.md", pattern: "aidir-render.mjs" install aidir |
| [S003](S003-plugin-list-json-banner.md) | claude plugin list --json, jq parse error, company license banner line | skills/skill-verify/SKILL.md |
| [S004](S004-rerun-on-live-transcript-select-by-key.md) | skill reruns script on own live transcript, row number drift, select by key, friction-scan --prompt | lib/friction-scan/scan.mjs |
| [S005](S005-fold-compare-cost-includes-judge.md) | fold-compare cost per run, judge cost included, subagent cost ratio inflated | scripts/evals/fold-compare.mjs |
| [S006](S006-precommit-shellcheck-newer-than-ci.md) | pre-commit shellcheck SC2337, grep -q in a pipe, commit blocked on old line, staged test file | .githooks/pre-commit |
