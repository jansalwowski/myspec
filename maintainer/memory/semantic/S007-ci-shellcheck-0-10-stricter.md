---
id: S007
type: semantic
hook: "ShellCheck CI fails, passes locally, SC2015 SC2317 SC2329, pinned version"
topic: shellcheck
feature: ""
created: 2026-12-21
verified: 2026-12-21
anchors: [{file: ".github/workflows/test.yml", pattern: "SHELLCHECK_VERSION: v0\\.10"}]
source_session: "2026-12-21-hook-script-speed-v3-16-1-release"
related: ["P010"]
---

# CI's pinned ShellCheck 0.10 flags what a newer local ShellCheck passes

CI runs `scripts/lint-sh.sh` with ShellCheck v0.10.0, pinned in `.github/workflows/test.yml`, at the default severity (style). It reports SC2015 (`A && B || C`) and SC2317/SC2329 (a function reached only indirectly, such as a stub that a sourced runner calls). A local ShellCheck 0.12 does not report these for the same code.

**Source**: #759 and #756 passed ShellCheck locally and failed the CI job (2026-12-20).
**Implication**: Write `if A; then B; else C; fi` in place of `A && B || C`. Mark an indirectly called stub with `# shellcheck disable=SC2317,SC2329 # <who calls it>`. To match CI locally, run `SHELLCHECK=<path to 0.10 binary> scripts/lint-sh.sh`.
