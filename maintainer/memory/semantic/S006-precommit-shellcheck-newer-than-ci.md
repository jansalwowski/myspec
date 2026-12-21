---
id: S006
type: semantic
hook: "shellcheck local and CI disagree, pre-commit SC2337, CI SC2015 SC2317 SC2329, passes locally fails CI, commit blocked on old line"
topic: shellcheck
feature: ""
created: 2026-12-19
verified: 2026-12-21
anchors: [{file: ".githooks/pre-commit", pattern: "shellcheck on PATH, or \\$SHELLCHECK"}, {file: ".github/workflows/test.yml", pattern: "SHELLCHECK_VERSION: v0\\.10"}]
source_session: "2026-12-19-triage-and-fix-ready-issues"
related: ["P014", "S008"]
---

# Local pre-commit shellcheck and CI's pinned shellcheck disagree both ways

The pre-commit hook runs the shellcheck on PATH (0.12 on the maintainer's machine). CI runs `scripts/lint-sh.sh` with v0.10.0, pinned in `.github/workflows/test.yml`, at the default severity (style). Each version flags code the other passes.

- **Local is stricter:** 0.12 flags SC2337 (`grep -q` at the end of a pipe under `pipefail`) on every line of a staged shell file, old lines included, so editing a test file can block the commit on a line you did not write.
- **CI is stricter:** 0.10 flags SC2015 (`A && B || C`) and SC2317/SC2329 (a function reached only indirectly, such as a stub that a sourced runner calls). 0.12 passes the same code.

**Source**: #726, `lib/tests/branch-cleanup.test.sh:207` blocked the commit while CI passed the line. #759 and #756 (2026-12-20) passed locally and failed the CI job.
**Implication**: For SC2337, fix the flagged line in the same PR with `grep -q pat <<< "$(cmd)"`, and say so in the PR body. Do not bypass with `--no-verify`. For CI, write `if A; then B; else C; fi` in place of `A && B || C`, and mark an indirectly called stub with `# shellcheck disable=SC2317,SC2329 # <who calls it>`. To match CI before pushing, run `SHELLCHECK=<path to 0.10 binary> scripts/lint-sh.sh`.
