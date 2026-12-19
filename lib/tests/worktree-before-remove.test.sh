#!/usr/bin/env bash
# Tests for worktree-before-remove.sh (#726): the project's
# isolation.beforeRemove commands, run before myspec removes a worktree.
#
# Builds a synthetic repo; no network.
# Usage: worktree-before-remove.test.sh [path-to-script]

set -uo pipefail

SCRIPT="${1:-$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../worktree-before-remove.sh}"

if [ ! -x "$SCRIPT" ]; then
  echo "FATAL: script not executable: $SCRIPT" >&2
  exit 1
fi
command -v jq >/dev/null 2>&1 || { echo "SKIP: jq not found"; exit 0; }

ROOT=$(cd "$(mktemp -d)" && pwd -P)
REPO="$ROOT/repo"
LOG="$ROOT/log"
mkdir -p "$REPO"
trap 'rm -rf "$ROOT"' EXIT

cd "$REPO" || exit 1
git init -q -b main .
git config user.email t@t
git config user.name t
echo base > base.txt
git add -A
git commit -qm init

PASS=0
FAIL=0
ok() {  # ok <desc> <status>
  if [ "$2" -eq 0 ]; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); printf 'FAIL  %s\n' "$1" >&2; fi
}
setting() {  # setting <json value>: writes the main checkout's .myspec.json
  jq -n --argjson v "$1" '{isolation: {beforeRemove: $v}}' > "$REPO/.myspec.json"
}

# A worktree path with a space and shell syntax in it: {path} must reach the
# command as one literal word, never as code.
WT="$ROOT/wt one \$(touch pwned)&touch pwned2"
git worktree add -q -b feat/a "$WT" main

# --- unset: nothing runs, nothing is printed ----------------------------------
rm -f "$REPO/.myspec.json"
OUT=$("$SCRIPT" "$WT" 2>&1); ok "unset: exits 0" $?
[ -z "$OUT" ]; ok "unset: prints nothing (got: $OUT)" $?

# --- one command: {path}, the environment and the working directory -----------
: > "$LOG"
setting "$(jq -n --arg l "$LOG" '"printf \"%s|%s|%s|%s\\n\" {path} \"$MYSPEC_WORKTREE\" \"$MYSPEC_BRANCH\" \"$PWD\" >> \"" + $l + "\""')"
OUT=$("$SCRIPT" "$WT" 2>&1); ok "string: exits 0 (output: $OUT)" $?
GOT=$(cat "$LOG"); [ "$GOT" = "$WT|$WT|feat/a|$REPO" ]; ok "string: {path}, MYSPEC_WORKTREE, MYSPEC_BRANCH, cwd = main checkout (got: $GOT)" $?
[ ! -e "$REPO/pwned" ] && [ ! -e "$ROOT/pwned" ] && [ ! -e "$REPO/pwned2" ]; ok "shell syntax in the path is not run" $?
grep -qF "beforeRemove" <<< "$OUT"; ok "string: says what it ran" $?

# --- a list: a failing command is reported, the next one still runs -----------
: > "$LOG"
setting "$(jq -n --arg l "$LOG" '["echo first >> \"" + $l + "\"; exit 3", "echo second >> \"" + $l + "\""]')"
OUT=$("$SCRIPT" "$WT" 2>&1); ok "list with a failure: still exits 0" $?
GOT=$(cat "$LOG"); [ "$GOT" = $'first\nsecond' ]; ok "list: both commands ran, in order (got: $GOT)" $?
grep -qF "exit 3" <<< "$OUT"; ok "list: the failure and its exit code are reported (got: $OUT)" $?

# --- run from a linked worktree, the main checkout's setting applies ----------
: > "$LOG"
setting "$(jq -n --arg l "$LOG" '"echo \"$PWD\" >> \"" + $l + "\""')"
(cd "$WT" && "$SCRIPT" "$WT" >/dev/null 2>&1); ok "from the worktree: exits 0" $?
GOT=$(cat "$LOG"); [ "$GOT" = "$REPO" ]; ok "from the worktree: runs in the main checkout (got: $GOT)" $?

# --- a command that reads stdin swallows neither the next commands nor input ----
: > "$LOG"
setting "$(jq -n --arg l "$LOG" '["cat >> \"" + $l + "\"", "echo next >> \"" + $l + "\""]')"
printf 'caller input\n' | "$SCRIPT" "$WT" >/dev/null 2>&1; ok "stdin: exits 0" $?
GOT=$(cat "$LOG"); [ "$GOT" = "next" ]; ok "stdin: a reading command gets nothing, and the next command still runs (got: $GOT)" $?

# --- a relative path is made absolute -----------------------------------------
: > "$LOG"
git worktree add -q -b feat/rel "$ROOT/wt-rel" main
mkdir -p "$REPO/sub"
setting "$(jq -n --arg l "$LOG" '"echo \"$MYSPEC_WORKTREE\" >> \"" + $l + "\""')"
(cd "$REPO/sub" && "$SCRIPT" ../../wt-rel >/dev/null 2>&1)
GOT=$(cat "$LOG"); [ "$GOT" = "$ROOT/wt-rel" ]; ok "relative path: MYSPEC_WORKTREE is absolute and clean (got: $GOT)" $?

# --- a bare clone with worktrees has no main checkout: the caller's runs it ---
: > "$LOG"
git clone -q --bare "$REPO" "$ROOT/bare.git"
git -C "$ROOT/bare.git" worktree add -q "$ROOT/bare-a" main
git -C "$ROOT/bare.git" worktree add -q -b feat/b "$ROOT/bare-b" main
jq -n --arg l "$LOG" '{isolation: {beforeRemove: ("echo \"$PWD $MYSPEC_BRANCH\" >> \"" + $l + "\"")}}' > "$ROOT/bare-a/.myspec.json"
(cd "$ROOT/bare-a" && "$SCRIPT" "$ROOT/bare-b" >/dev/null 2>&1)
GOT=$(cat "$LOG"); [ "$GOT" = "$ROOT/bare-a feat/b" ]; ok "bare clone: runs from the caller's checkout (got: $GOT)" $?

# --- a wrong type is reported, never fatal ------------------------------------
setting '{"run": "echo x"}'
OUT=$("$SCRIPT" "$WT" 2>&1); ok "wrong type: exits 0" $?
grep -qiF "beforeRemove" <<< "$OUT"; ok "wrong type: is reported (got: $OUT)" $?

# --- usage ---------------------------------------------------------------------
"$SCRIPT" >/dev/null 2>&1
[ $? -eq 2 ]; ok "no argument: usage error" $?

printf '\n%d passed, %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
