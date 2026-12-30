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
# The stop's budget and cap sentinel, as the hook sets them up (R13).
gate_budget_init
CAP_SENTINEL="$ROOT/cap"
CONFIG="$REPO/.claude/verification.json"

# --- stamp_covers ----------------------------------------------------------------
stamp_covers "$CONFIG" && ok || fail "a stamp on this tree after the last code write covers the stop"
case "$STAMP_NOTE" in "Suite reused"*) ok ;; *) fail "the note names the reuse (got: $STAMP_NOTE)" ;; esac
# A session file it cannot read is no reason to approve.
(
  session_stamp_facts() { :; }
  stamp_covers "$CONFIG" && exit 1 || exit 0
) && ok || fail "an unreadable session file (no answer from session_stamp_facts) runs the checks"
# An untracked file the session did not write: another tree.
echo stray > "$REPO/src/stray.ts"
stamp_covers "$CONFIG" && fail "a tree changed without a session write is not covered" || ok
rm "$REPO/src/stray.ts"
# A tree that cannot be keyed is not covered.
(
  # shellcheck disable=SC2317,SC2329 # called by stamp_covers
  stamp_tree_key() { return 1; }
  stamp_covers "$CONFIG" && exit 1 || exit 0
) && ok || fail "a tree that cannot be keyed runs the checks"
stamp_covers "$CONFIG" && ok || fail "back on the stamped tree: covered again"

# --- the tree key's listing and what differs --------------------------------
L1="$ROOT/l1" L2="$ROOT/l2"
echo d > "$REPO/src/del.ts"; git -C "$REPO" add src/del.ts && git -C "$REPO" commit -q -m del
k1=$(stamp_tree_key "$REPO" "$L1")
eq "$k1" "$(git hash-object --stdin < "$L1")" "stamp_tree_key: the key is the hash of the listing it writes"
echo three >> "$REPO/src/a.ts"; echo new > "$REPO/src/new.ts"; rm "$REPO/src/del.ts"
mkdir -p "$REPO/.claude/state/x"; echo s > "$REPO/.claude/state/x/s"
k2=$(stamp_tree_key "$REPO" "$L2")
[ "$k1" != "$k2" ] && ok || fail "stamp_tree_key: an edit, a new file and a removed entry change the key"
eq "src/a.ts src/del.ts src/new.ts" "$(stamp_list_diff "$L1" "$L2" | tr '\n' ' ' | sed 's/ $//')" "stamp_list_diff: the changed, added and removed paths, .claude/state left out"
git -C "$REPO" checkout -q -- src/a.ts src/del.ts; rm -rf "$REPO/src/new.ts" "$REPO/.claude/state/x"
eq "$k1" "$(stamp_tree_key "$REPO")" "stamp_tree_key: back to the same tree, the same key"
# stamp_changed reads the stamp's listing, and only the one its key names.
stamp_read "$REPO"
stamp_changed "$REPO" "$(printf '%s' "$STAMP_JSON" | jq -r .tree)" "$L2" && eq "src/a.ts" "$(printf '%s\n' "$STAMP_CHANGED" | grep -x src/a.ts)" "stamp_changed: against the stamp's listing" \
  || fail "stamp_changed: the stamp's listing is read"
stamp_changed "$REPO" "0000" "$L2" && fail "stamp_changed: a listing that does not match the key fails" || ok

# --- only paths under the checkout's aiDir ----------------------------------
stamp_aidir_only "$REPO" $'.ai/features/f/plan.md\n.ai/log.md' && ok || fail "stamp_aidir_only: paths under .ai/ (the default aiDir)"
stamp_aidir_only "$REPO" $'.ai/plan.md\npackage.json' && fail "stamp_aidir_only: one path outside fails" || ok
stamp_aidir_only "$REPO" '.aidocs/x.md' && fail "stamp_aidir_only: a sibling sharing the prefix is outside" || ok
for bad in '../up' '/abs' '.' 'a/../..'; do
  jq -nc --arg a "$bad" '{aiDir: $a}' > "$REPO/.myspec.json"
  stamp_aidir_only "$REPO" "$bad/x.md" && fail "stamp_aidir_only: aiDir $bad allows nothing" || ok
done
rm -f "$REPO/.myspec.json"

# --- git_paths --------------------------------------------------------------------
echo x > "$REPO/src/zażółć.ts"
eq "src/zażółć.ts" "$(git_paths "$REPO" ls-files -o -z --exclude-standard)" "git_paths: a non-ASCII name unquoted"
touch "$REPO/src/two"$'\n'"lines.ts"
git_paths "$REPO" ls-files -o -z --exclude-standard >/dev/null && fail "git_paths: a name with a newline fails" || ok
git_paths "$REPO" diff --name-only -z not-a-ref >/dev/null && fail "git_paths: a failing git fails" || ok

# --- suite_lock (R17, #810) -------------------------------------------------------
# A plain directory as the checkout: the lock sits in its .claude/state/locks.
LROOT="$ROOT/lockroot"
mkdir -p "$LROOT"
SLOCK=$(lock_dir_for "$LROOT" suite)
dead_pid() { sh -c 'exit 0' & local p=$!; wait "$p" 2>/dev/null; printf '%s' "$p"; }
stale_suite_lock() { rm -rf "$SLOCK" "$SLOCK.takeover"; mkdir -p "$SLOCK"; dead_pid > "$SLOCK/pid"; }

# A mkdir that reports success on a directory that already exists (uutils
# coreutils 0.10, the default on Ubuntu 26.04, does under contention) does
# not let a waiter take a live holder's lock: the pid file is the claim.
rm -rf "$SLOCK"; mkdir -p "$SLOCK"; sleep 30 & holder=$!; printf '%s\n' "$holder" > "$SLOCK/pid"
(mkdir() { command mkdir -p "$@" 2>/dev/null; return 0; }; suite_lock "$LROOT" > "$ROOT/loose.out" 2>/dev/null) &
loose=$!
sleep 2
kill "$loose" 2>/dev/null; wait "$loose" 2>/dev/null
eq "" "$(cat "$ROOT/loose.out")" "suite_lock: a mkdir that succeeds on an existing lock does not take it"
eq "$holder" "$(cat "$SLOCK/pid")" "suite_lock: a mkdir that succeeds on an existing lock leaves its pid"
kill "$holder" 2>/dev/null; wait "$holder" 2>/dev/null

# A lock or mutex removed between the existence check and the age check
# (mtime_of prints 0 for a missing path) is not judged stale: removing it
# would remove the fresh one another waiter has just made in its place.
rm -rf "$SLOCK" "$SLOCK.takeover"; mkdir -p "$SLOCK" "$SLOCK.takeover"
out=$(mtime_of() { printf 0; }; suite_lock_stale "$SLOCK" && printf stale || printf fresh)
eq fresh "$out" "suite_lock_stale: a lock whose age reads as 0 (gone mid-check) is not stale"
(mtime_of() { printf 0; }; sleep() { :; }; suite_takeover "$SLOCK")
[ -e "$SLOCK.takeover" ] && ok || fail "suite_takeover: a mutex whose age reads as 0 (gone mid-check) is not removed"
# A mutex directory left by an older version that died holding it is still
# removed once old.
rm -rf "$SLOCK.takeover"; mkdir -p "$SLOCK.takeover"
(mtime_of() { printf 1; }; sleep() { :; }; suite_takeover "$SLOCK")
[ -e "$SLOCK.takeover" ] && fail "suite_takeover: an old mutex directory is removed" || ok
rm -rf "$SLOCK" "$SLOCK.takeover"

# A lock released and taken anew between reading its pid and testing it
# (#959): cat hands out the dead pid, and this process holds the lock by the
# time the pid is tested. The swap waits for the look under the mutex.
stale_suite_lock
# shellcheck disable=SC2317,SC2329 # called by the takeover
(cat() { command cat "$@"; if [ -e "$SLOCK.takeover" ] && [ "$1" = "$SLOCK/pid" ]; then printf '%s\n' "$$" > "$SLOCK/pid"; fi; }
  suite_takeover "$SLOCK")
eq "$$" "$(cat "$SLOCK/pid" 2>/dev/null)" "suite_takeover: leaves a lock taken anew since its pid was read"
stale_suite_lock
suite_takeover "$SLOCK"
[ -e "$SLOCK" ] && fail "suite_takeover: removes the lock of a holder that is gone" || ok

# suite_lock gives up once no running process has held the lock for longer
# than the takeover grace, instead of waiting for good (review of #814,
# #970). On a full disk the claim leaves no pid file, or an empty one, or
# cannot take the mutex for a dead holder's lock. A live holder is waited
# for without a limit. Time is the count of waits, so a slow machine cannot
# fail this: a lock is old after 10, and 60 is for good.
# shellcheck disable=SC2317,SC2329 # called by suite_lock
timed_suite_lock() (  # timed_suite_lock <claim: none|empty|works> [<waits until the holder ends>]
  waits=0 ends=${2:-0}
  sleep() {
    waits=$((waits + 1))
    [ "$waits" -lt 60 ] || exit
    [ "$waits" -ne "$ends" ] || rm -rf "$SLOCK"
  }
  lock_older_than_10s() { [ "$waits" -gt 10 ]; }
  case "$1" in
    none)  claim_file() { return 1; } ;;
    empty) claim_file() { [ -e "$1" ] || : > "$1"; return 1; } ;;
  esac
  suite_lock "$LROOT" >/dev/null 2>&1
  printf 'rc=%s after %s' "$?" "$waits"
)
rm -rf "$SLOCK" "$SLOCK.takeover"
eq "rc=1 after 15" "$(timed_suite_lock none)" "suite_lock: a pid file that cannot be made fails the lock, not a wait for good"
rm -rf "$SLOCK" "$SLOCK.takeover"
eq "rc=1 after 15" "$(timed_suite_lock empty)" "suite_lock: a pid file left empty fails the lock, not a wait for good"
stale_suite_lock
eq "rc=1 after 15" "$(timed_suite_lock empty)" "suite_lock: a dead holder's lock that cannot be taken over fails, not a wait for good"
rm -rf "$SLOCK" "$SLOCK.takeover"; mkdir -p "$SLOCK"
eq "rc=0 after 11" "$(timed_suite_lock works)" "suite_lock: a lock left with no pid file is taken over after the grace"
rm -rf "$SLOCK"; mkdir -p "$SLOCK"; printf '%s\n' "$$" > "$SLOCK/pid"
eq "rc=0 after 40" "$(timed_suite_lock works 40)" "suite_lock: a live holder is waited for past the limit"
rm -rf "$SLOCK" "$SLOCK.takeover"

# Waiters started together against one dead-pid lock: each gets the lock in
# turn, never two at once. Each waiter is its own process, as each
# verify-suite run is, marks its hold with an atomic mkdir, and releases the
# lock as verify-suite.sh's EXIT trap does.
# shellcheck disable=SC2016 # expanded by the inner shell, from its arguments
suite_waiter() {
  "$BASH" -c '
    . "$1/hook-core.sh"; . "$1/session-event.sh"; . "$1/stop-gate/arm.sh"; . "$1/stop-gate/run.sh"; . "$1/stop-gate/stamp.sh"
    L=$(suite_lock "$2" 2>/dev/null) || { echo unlocked >> "$3"; exit 0; }
    if mkdir "$3.held" 2>/dev/null; then sleep 0.2; rmdir "$3.held"; else echo overlap >> "$3"; fi
    echo held >> "$3"
    [ "$(cat "$L/pid" 2>/dev/null)" != "$$" ] || rm -rf "$L"' _ "$LIB" "$LROOT" "$1"
}
for trial in 1 2; do
  log="$ROOT/suite-race-$trial"
  : > "$log"
  stale_suite_lock
  wpids=()
  for _ in 1 2 3 4 5 6; do
    suite_waiter "$log" &
    wpids+=("$!")
  done
  for p in "${wpids[@]}"; do wait "$p"; done
  eq 0 "$(grep -c overlap "$log")" "suite_lock trial $trial: no two waiters hold a taken-over lock at once"
  eq 6 "$(grep -c held "$log")" "suite_lock trial $trial: every waiter gets the lock in turn"
done
[ -e "$SLOCK.takeover" ] && fail "suite_lock: no takeover mutex is left behind" || ok

# The lock names the session that started the run (#950), and a takeover
# leaves nothing of the dead holder's.
rm -rf "$SLOCK"
(CLAUDE_CODE_SESSION_ID=sess-a; suite_lock "$LROOT" >/dev/null)
eq sess-a "$(cat "$SLOCK/session" 2>/dev/null)" "suite_lock: records the session id"
stale_suite_lock
echo sess-a > "$SLOCK/session"
(unset CLAUDE_CODE_SESSION_ID; suite_lock "$LROOT" >/dev/null)
eq no "$([ -e "$SLOCK/session" ] && echo yes || echo no)" "suite_lock: no session id outside Claude Code, nor the dead holder's"
rm -rf "$SLOCK"

printf 'stop-gate-stamp: %s passed, %s failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
