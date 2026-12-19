---
id: S006
type: semantic
hook: "pre-commit shellcheck SC2337, grep -q in a pipe, commit blocked on old line, staged test file"
topic: shellcheck
feature: ""
created: 2026-12-19
verified: 2026-12-19
anchors: [{file: ".githooks/pre-commit", pattern: "shellcheck on PATH, or \\$SHELLCHECK"}]
source_session: "2026-12-19-triage-and-fix-ready-issues"
related: ["P014"]
---

# Local pre-commit shellcheck can be newer than CI's

The pre-commit hook runs the shellcheck on PATH (0.12 on the maintainer's machine), while CI pins its own version. Shellcheck 0.12 flags SC2337 (`grep -q` at the end of a pipe under `pipefail`) on every line of a staged shell file, old lines included, so editing a test file can block the commit on a line you did not write.

**Source**: #726, `lib/tests/branch-cleanup.test.sh:207` blocked the commit; CI passed the same line.
**Implication**: fix the flagged line in the same PR with `grep -q pat <<< "$(cmd)"`, and say so in the PR body. Do not bypass with `--no-verify`.
