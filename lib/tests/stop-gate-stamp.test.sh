#!/usr/bin/env bash
# Function tests for lib/stop-gate/stamp.sh (docs/stop-gate.md R17): what
# stamp_covers accepts, that it fails closed when the session file cannot be
# read, and git_paths' unquoted listing. The end-to-end counts are in
# lib/tests/verify-suite.test.sh and hooks/tests/verify-before-stop-stamp.test.sh.
#
# Usage: stop-gate-stamp.test.sh

set -uo pipefail

HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
LIB="$HERE/.."
TMP_BASE=$(cd "${TMPDIR:-/tmp}" && pwd -P)
ROOT=$(mktemp -d "$TMP_BASE/stamp.XXXXXX")
trap 'rm -rf "$ROOT"' EXIT

PASS=0
FAIL=0
ok()   { PASS=$((PASS + 1)); }
fail() { FAIL=$((FAIL + 1)); printf 'FAIL  %s\n' "$1" >&2; }
eq() {  # eq <want> <got> <desc>
  if [ "$1" = "$2" ]; then ok; else fail "$3 (want $1, got $2)"; fi
}

# shellcheck source=lib/hook-core.sh
. "$LIB/hook-core.sh"
# shellcheck source=lib/session-event.sh
. "$LIB/session-event.sh"
# shellcheck source=lib/stop-gate/arm.sh
. "$LIB/stop-gate/arm.sh"
# shellcheck source=lib/stop-gate/run.sh
. "$LIB/stop-gate/run.sh"
# shellcheck source=lib/stop-gate/stamp.sh
. "$LIB/stop-gate/stamp.sh"

REPO="$ROOT/repo"
mkdir -p "$REPO/.claude" "$REPO/src"
git init -q -b main "$REPO"
git -C "$REPO" config user.email t@t
git -C "$REPO" config user.name t
printf '{"checks":[{"name":"ok","command":"true","required":true}]}\n' > "$REPO/.claude/verification.json"
printf '.claude/state/\n' > "$REPO/.gitignore"
echo one > "$REPO/src/a.ts"
git -C "$REPO" add -A && git -C "$REPO" commit -q -m init
git -C "$REPO" checkout -q -b feature
echo two >> "$REPO/src/a.ts" && git -C "$REPO" commit -q -am feature
SESSION_ID="stamp-$$"
mkdir -p "$REPO/.claude/state/sessions"
jq -nc --arg r "$REPO" --argjson at $(( $(date +%s) - 100 )) '{t: "write", root: $r, rel: "src/a.ts", kind: "code", at: $at}' \
  > "$REPO/.claude/state/sessions/$SESSION_ID.jsonl"
(cd "$REPO" && bash "$LIB/verify-suite.sh" >/dev/null 2>&1)

arm_init "$REPO"
arm_root "$REPO"
CONFIG="$REPO/.claude/verification.json"

# --- stamp_covers ----------------------------------------------------------------
stamp_covers "$CONFIG" && ok || fail "a stamp on this tree after the last code write covers the stop"
case "$STAMP_NOTE" in "Suite reused"*) ok ;; *) fail "the note names the reuse (got: $STAMP_NOTE)" ;; esac
# A session file it cannot read is no reason to approve.
(
  session_query() { :; }
  stamp_covers "$CONFIG" && exit 1 || exit 0
) && ok || fail "an unreadable session file (no answer from session_query) runs the checks"
# An untracked file the session did not write: another tree.
echo stray > "$REPO/src/stray.ts"
stamp_covers "$CONFIG" && fail "a tree changed without a session write is not covered" || ok
rm "$REPO/src/stray.ts"
# A tree that cannot be keyed is not covered.
(
  stamp_tree_key() { return 1; }
  stamp_covers "$CONFIG" && exit 1 || exit 0
) && ok || fail "a tree that cannot be keyed runs the checks"
stamp_covers "$CONFIG" && ok || fail "back on the stamped tree: covered again"

# --- git_paths --------------------------------------------------------------------
echo x > "$REPO/src/zażółć.ts"
eq "src/zażółć.ts" "$(git_paths "$REPO" ls-files -o -z --exclude-standard)" "git_paths: a non-ASCII name unquoted"
touch "$REPO/src/two"$'\n'"lines.ts"
git_paths "$REPO" ls-files -o -z --exclude-standard >/dev/null && fail "git_paths: a name with a newline fails" || ok
git_paths "$REPO" diff --name-only -z not-a-ref >/dev/null && fail "git_paths: a failing git fails" || ok

printf 'stop-gate-stamp: %s passed, %s failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
