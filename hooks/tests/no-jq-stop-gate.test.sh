#!/usr/bin/env bash
# The hooks without jq (#830): the suites of the stop gate (verify-before-stop.sh),
# run again with jq hidden from the hook (lib/tests/hide-jq.sh), must pass
# with Node.js 18 or later as they do with jq. hooks/tests/no-jq.test.sh
# holds the other hooks' suites and the cases with neither tool.
#
# Usage: no-jq-stop-gate.test.sh

set -uo pipefail

PLUGIN=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
# shellcheck source=lib/tests/hide-jq.sh
. "$PLUGIN/lib/tests/hide-jq.sh"
command -v node >/dev/null 2>&1 || { echo "FATAL: the suite needs node" >&2; exit 1; }

PASS=0
FAIL=0
ok()   { PASS=$((PASS + 1)); }
fail() { FAIL=$((FAIL + 1)); printf 'FAIL  %s\n' "$1" >&2; }

ROOT=$(cd "$(mktemp -d "${TMPDIR:-/tmp}/no-jq.XXXXXX")" && pwd -P)
trap 'rm -rf "$ROOT"' EXIT
NO_JQ=$(path_without_jq "$ROOT/nojq")

suites_without_jq "$PLUGIN" "$ROOT" "$NO_JQ" hooks/tests/verify-before-stop-timeout \
  hooks/tests/verify-before-stop hooks/tests/verify-before-stop-attribution \
  hooks/tests/verify-before-stop-check-scope hooks/tests/verify-before-stop-content \
  hooks/tests/verify-before-stop-implement-marker hooks/tests/verify-before-stop-regression \
  hooks/tests/verify-before-stop-stamp hooks/tests/verify-before-stop-subagent

printf '\n%d passed, %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
