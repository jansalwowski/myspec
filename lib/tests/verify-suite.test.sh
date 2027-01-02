#!/usr/bin/env bash
# Tests for lib/verify-suite.sh and the verify stamp (lib/stop-gate/stamp.sh),
# docs/stop-gate.md R17 (#749). Each check appends a line to a counter file,
# so every test counts real runs: a fresh tree runs each check once, the same
# tree reuses them, any source change runs them again, a failed check is
# never reused as a pass, and a check whose `paths` match nothing that
# changed since its pass is reused across that change.
#
# Usage: verify-suite.test.sh

# shellcheck disable=SC2016 # $CNT in a check command is filled in by fixture
set -uo pipefail
# shellcheck source=lib/tests/parts.sh
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/parts.sh"
parts "1 2 3 4" "$@"

HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
SUITE="$HERE/../verify-suite.sh"
TMP_BASE=$(cd "${TMPDIR:-/tmp}" && pwd -P)
ROOT=$(mktemp -d "$TMP_BASE/verify-suite.XXXXXX")
trap 'rm -rf "$ROOT"' EXIT

PASS=0
FAIL=0
ok()   { PASS=$((PASS + 1)); }
fail() { FAIL=$((FAIL + 1)); printf 'FAIL  %s\n' "$1" >&2; }
expect() {  # expect <want> <got> <desc>
  if [ "$1" = "$2" ]; then ok; else fail "$3 (want $1, got $2)"; fi
}
expect_in() {  # expect_in <needle> <haystack> <desc>
  case "$2" in *"$1"*) ok ;; *) fail "$3 (no '$1' in: $2)" ;; esac
}

# fixture <name> <checks json> -> REPO, a feature branch off main with one
# commit, and CNT, the counter file the checks append to ($CNT in a check's
# command is the file's path).
fixture() {
  REPO="$ROOT/$1"
  CNT="$ROOT/$1.count"
  : > "$CNT"
  mkdir -p "$REPO/.claude" "$REPO/src" "$REPO/docs"
  git init -q -b main "$REPO"
  git -C "$REPO" config user.email t@t
  git -C "$REPO" config user.name t
  printf '%s\n' "${2//\$CNT/$CNT}" > "$REPO/.claude/verification.json"
  printf '.claude/state/\nignored/\n' > "$REPO/.gitignore"
  echo one > "$REPO/src/a.ts"
  git -C "$REPO" add -A
  git -C "$REPO" commit -q -m init
  git -C "$REPO" checkout -q -b feature
  echo two >> "$REPO/src/a.ts"
  git -C "$REPO" commit -q -am feature
}
count() { find "$1" -maxdepth 1 -mindepth 1 -name "$2" 2>/dev/null | wc -l | tr -d ' '; }  # count <dir> <glob>
runs() { grep -c "^${1:-}" "$CNT" 2>/dev/null || true; }
suite() { (cd "$REPO" && bash "$SUITE" "$@" 2>&1); }

ONE='{"checks":[{"name":"count","command":"echo count >> \"$CNT\"","required":true}]}'

if part 1; then
# --- a fresh tree runs once; the same tree reuses -----------------------------
fixture fresh "$ONE"
out=$(suite --log "$ROOT/fresh.log"); rc=$?
expect 0 "$rc" "fresh tree: exit 0"
expect 1 "$(runs)" "fresh tree: the check runs once"
expect_in "passed  count" "$out" "fresh tree: prints the pass"
expect "HEAD $(git -C "$REPO" rev-parse HEAD)" "$(head -1 "$ROOT/fresh.log")" "log: starts with HEAD"
expect_in "## count: echo count" "$(cat "$ROOT/fresh.log")" "log: heads the check with its command"
expect_in "exit 0" "$(cat "$ROOT/fresh.log")" "log: the exit code"
out=$(suite --log "$ROOT/fresh.log"); rc=$?
expect 0 "$rc" "same tree: exit 0"
expect 1 "$(runs)" "same tree: the check is not run again"
expect_in "reused  count" "$out" "same tree: prints reused"
expect_in "exit 0 (reused" "$(cat "$ROOT/fresh.log")" "same tree: the log says reused"
# A commit of the same content is the same tree.
git -C "$REPO" commit -q --allow-empty -m empty
suite >/dev/null
expect 1 "$(runs)" "an empty commit: the tree is the same, reused"
# Writes under .claude/state/ (session files, the stamp) and ignored files
# are not part of the tree.
mkdir -p "$REPO/ignored"; echo x > "$REPO/ignored/build.out"
suite >/dev/null
expect 1 "$(runs)" "an ignored file: reused"

# --- any source change runs it again ------------------------------------------
echo three >> "$REPO/src/a.ts"
suite >/dev/null
expect 2 "$(runs)" "an uncommitted edit: runs again"
echo new > "$REPO/src/b.ts"
suite >/dev/null
expect 3 "$(runs)" "an untracked file: runs again"
git -C "$REPO" add -A && git -C "$REPO" commit -q -m b
suite >/dev/null
expect 3 "$(runs)" "committing what it checked: the same tree, reused"
echo doc > "$REPO/docs/notes.md"
suite >/dev/null
expect 4 "$(runs)" "a doc change: a check without paths runs again"

# --- a changed check definition runs it again ---------------------------------
printf '%s\n' "${ONE//\$CNT/$CNT}" | jq -c '.checks[0].command += " # v2"' > "$REPO/.claude/verification.json"
git -C "$REPO" commit -q -am v2
suite >/dev/null
expect 5 "$(runs)" "a changed command: runs again"

# --- only a change under ${aiDir}/ keeps a check without paths (review of #756)
fixture aidir "$ONE"
suite >/dev/null
mkdir -p "$REPO/.ai/features/f"; echo "- [x] task 1" > "$REPO/.ai/features/f/implementation-plan.md"
out=$(suite)
expect 1 "$(runs)" "a plan edit under aiDir: a check without paths is reused"
expect_in "reused  count" "$out" "a plan edit under aiDir: prints reused"
git -C "$REPO" add -A && git -C "$REPO" commit -q -m plan
suite >/dev/null
expect 1 "$(runs)" "the plan edit committed: still reused"
mkdir -p "$REPO/.ai/scripts"; echo 'echo sync' > "$REPO/.ai/scripts/sync.sh"
suite >/dev/null
expect 2 "$(runs)" "a code file under aiDir (.ai/scripts/sync.sh): runs again"
git -C "$REPO" add -A && git -C "$REPO" commit -q -m sync
echo '{"strict":true}' > "$REPO/tsconfig.json"
suite >/dev/null
expect 3 "$(runs)" "a tsconfig.json beside it: runs again"
git -C "$REPO" add -A && git -C "$REPO" commit -q -m ts
echo '{"lockfileVersion":3}' > "$REPO/package-lock.json"; echo note >> "$REPO/.ai/features/f/implementation-plan.md"
suite >/dev/null
expect 4 "$(runs)" "a lockfile and a plan edit together: runs again"

# --- a failed check is never reused as a pass ---------------------------------
fixture red '{"checks":[{"name":"red","command":"echo red >> \"$CNT\"; exit 1","required":true},{"name":"green","command":"echo green >> \"$CNT\"","required":true}]}'
out=$(suite); rc=$?
expect 1 "$rc" "a failure: exit 1"
expect_in "failed  red (exit 1)" "$out" "a failure: named with its exit code"
out=$(suite); rc=$?
expect 1 "$rc" "a failure on the same tree: still exit 1"
expect 2 "$(runs red)" "a failure on the same tree: the failed check runs again"
expect 1 "$(runs green)" "a failure on the same tree: the passing check is reused"

# --- paths: reused across a change its globs do not match --------------------
fixture paths '{"checks":[{"name":"src","command":"echo src >> \"$CNT\"","required":true,"paths":["src/**"]},{"name":"all","command":"echo all >> \"$CNT\"","required":true}]}'
suite >/dev/null
echo doc > "$REPO/docs/holistic-review.md"; echo log > "$REPO/CHANGELOG.md"
git -C "$REPO" add -A && git -C "$REPO" commit -q -m docs
out=$(suite)
expect 1 "$(runs src)" "paths: a doc-only change does not rerun a src/** check"
expect 2 "$(runs all)" "paths: a check without paths runs again"
echo again >> "$REPO/src/a.ts"
suite >/dev/null
expect 2 "$(runs src)" "paths: a change under src/ runs it again"
# An unusable paths setting is no reason to reuse.
fixture badpaths '{"checks":[{"name":"bad","command":"echo bad >> \"$CNT\"","required":true,"paths":["../x"]}]}'
suite >/dev/null
echo doc > "$REPO/docs/a.md"
suite >/dev/null
expect 2 "$(runs bad)" "paths: an unusable glob runs the check again"

# --- the base ref is part of the stamp -----------------------------------------
fixture base "$ONE"
suite >/dev/null
# main fast-forwarded to the branch: the merge base is now HEAD, the tree
# is the same, and a diffCommand would see another range.
git -C "$REPO" branch -q -f main feature
suite >/dev/null
expect 2 "$(runs)" "another base ref on the same tree: runs again"

# --- no stamp when the run changed the tree -----------------------------------
fixture writer '{"checks":[{"name":"writer","command":"echo w >> \"$CNT\"; date +%s%N > src/stamp.ts","required":true}]}'
out=$(suite)
expect_in "no verify stamp recorded" "$out" "a check that writes into the tree: says no stamp"
suite >/dev/null
expect 2 "$(runs)" "a check that writes into the tree: never reused"

# --- MYSPEC_SESSION_FILES: what the branch and the working tree changed -------
fixture files '{"checks":[{"name":"files","command":"printf \"%s\\n\" \"$MYSPEC_SESSION_FILES\" > ../files.out","required":true}]}'
echo u > "$REPO/src/untracked.ts"
suite >/dev/null
expect "src/a.ts src/untracked.ts" "$(tr '\n' ' ' < "$ROOT/files.out" | sed 's/ *$//')" "MYSPEC_SESSION_FILES: committed and untracked changes against the base"

# The list also comes as a file, at any size.
fixture filesfile '{"checks":[{"name":"ff","command":"printf \"%s|%s\\n\" \"${MYSPEC_SESSION_FILES-UNSET}\" \"$(cat \"$MYSPEC_SESSION_FILES_FILE\")\" > ../ff.out","required":true}]}'
out=$(suite); rc=$?
expect 0 "$rc" "a small list: exit 0"
expect "src/a.ts|src/a.ts" "$(cat "$ROOT/ff.out")" "a small list: the variable and the file hold it"
fixture biglist '{"checks":[{"name":"big","command":"printf \"%s\\n\" \"${MYSPEC_SESSION_FILES-UNSET}\" | head -1 > ../big.var; wc -l < \"$MYSPEC_SESSION_FILES_FILE\" | tr -d \" \" > ../big.count","required":true}]}'
mkdir -p "$REPO/src/a-rather-long-directory-name"
for i in $(seq 1 4000); do : > "$REPO/src/a-rather-long-directory-name/file-$i.ts"; done
out=$(suite); rc=$?
# Over 100000 bytes on any OS (Linux refuses one string over 128 KiB).
bytes=$(cd "$REPO" && find src/a-rather-long-directory-name -type f | wc -c | tr -d ' ')
expect 1 "$(( bytes > 100000 ))" "4000 paths: the list is over 100000 bytes"
expect 0 "$rc" "4000 paths: the suite does not fail"
expect 4001 "$(cat "$ROOT/big.count" 2>/dev/null)" "4000 paths: MYSPEC_SESSION_FILES_FILE holds every path"
expect UNSET "$(cat "$ROOT/big.var" 2>/dev/null)" "4000 paths: MYSPEC_SESSION_FILES is not set"
expect_in "MYSPEC_SESSION_FILES is not set" "$out" "4000 paths: the run prints a note that the list is in the file"

# A file the branch deleted is not exported: there is nothing to check.
fixture deleted '{"checks":[{"name":"files","command":"printf \"%s\\n\" \"$MYSPEC_SESSION_FILES\" > ../deleted.out","required":true}]}'
echo old > "$REPO/src/old.ts"; echo gone > "$REPO/src/gone.ts"
git -C "$REPO" checkout -q main && git -C "$REPO" add -A && git -C "$REPO" commit -q -m old && git -C "$REPO" checkout -q feature && git -C "$REPO" merge -q main
git -C "$REPO" branch -q -f main HEAD
git -C "$REPO" rm -q src/old.ts && git -C "$REPO" commit -q -m "drop old"
rm "$REPO/src/gone.ts"
suite >/dev/null
expect "" "$(grep -E 'src/(old|gone)\.ts' "$ROOT/deleted.out")" "MYSPEC_SESSION_FILES: a deleted file (committed or not) is not exported"
fi  # part 1

if part 2; then
# --- the suite lock: only a dead holder's lock is taken over ----------------
fixture suitelock "$ONE"
slock="$REPO/.claude/state/locks/suite-$(printf '%s' "$REPO" | cksum | cut -d' ' -f1)"
mkdir -p "$slock"
(cd "$REPO" && bash "$SUITE" >/dev/null 2>&1) &
waiter=$!
sleep 2
expect 0 "$(runs)" "a suite lock with no pid yet (its holder starting): not taken over"
# The pid of a process that has exited (a kill right after a fork can catch
# the child before it execs, while it still runs this script's EXIT trap).
dead=$(sh -c 'echo $$')
echo "$dead" > "$slock/pid"
wait "$waiter"
expect 1 "$(runs)" "a suite lock whose pid is dead: taken over, the check runs"
# One with no pid whose directory is older than the 10 s grace: its holder
# died before writing it, taken over.
fixture stalelock "$ONE"
slock="$REPO/.claude/state/locks/suite-$(printf '%s' "$REPO" | cksum | cut -d' ' -f1)"
mkdir -p "$slock"; touch -t "$(date -r $(( $(date +%s) - 60 )) +%Y%m%d%H%M.%S 2>/dev/null || date -d @$(( $(date +%s) - 60 )) +%Y%m%d%H%M.%S)" "$slock"
# In its own process group, so a run that waits forever (no takeover) is
# killed whole, its lock loop included.
set -m
(cd "$REPO" && exec bash "$SUITE" >/dev/null 2>&1) &
waiter=$!
set +m
for _ in 1 2 3 4 5 6 7 8 9 10; do [ -s "$CNT" ] && break; sleep 1; done
kill -KILL -- "-$waiter" 2>/dev/null; wait "$waiter" 2>/dev/null
expect 1 "$(runs)" "a suite lock with no pid, older than 10 s: taken over, the check runs"

# A lock that is no longer this run's (its pid file names another process)
# is left alone when the run ends.
slock="$ROOT/foreign/.claude/state/locks/suite-$(printf '%s' "$ROOT/foreign" | cksum | cut -d' ' -f1)"
fixture foreign "{\"checks\":[{\"name\":\"steal\",\"command\":\"echo 1 > '$slock/pid'\",\"required\":true}]}"
suite >/dev/null
expect 1 "$([ -d "$slock" ] && echo 1 || echo 0)" "a suite lock another process now holds: not removed at the end"
expect 1 "$(cat "$slock/pid" 2>/dev/null)" "a suite lock another process now holds: its pid is left as it is"

# Two waiters that read the same dead pid: exactly one takes the lock (the
# other must not remove the lock the first just took). kill is slowed, by 1 s
# in one waiter and 2 s in the other, so both read the dead pid and the
# second acts after the first has taken the lock.
fixture race "$ONE"
slock="$REPO/.claude/state/locks/suite-$(printf '%s' "$REPO" | cksum | cut -d' ' -f1)"
mkdir -p "$slock"; sh -c 'echo $$' > "$slock/pid"
LIBS=". '$HERE/../hook-core.sh'; . '$HERE/../session-event.sh'; . '$HERE/../stop-gate/arm.sh'; . '$HERE/../stop-gate/run.sh'; . '$HERE/../stop-gate/stamp.sh'"
set -m
for w in 1 2; do
  bash -c "$LIBS"'; W=$3; kill() { sleep "$W"; command kill "$@"; }; suite_lock "$1" > "$2"; sleep 20' _ "$REPO" "$ROOT/race.$w" "$w" 2>/dev/null &
  eval "racer$w=\$!"
done
set +m
sleep 9
expect 1 "$(cat "$ROOT/race.1" "$ROOT/race.2" 2>/dev/null | grep -c .)" "two waiters on one dead-pid lock: exactly one takes it"
# shellcheck disable=SC2154 # set by the eval above
kill -KILL -- "-$racer1" "-$racer2" 2>/dev/null; wait "$racer1" "$racer2" 2>/dev/null
fi  # part 2

if part 3; then
# --- the stop gate's lock is shared --------------------------------------------
fixture locked "$ONE"
lockdir="$REPO/.claude/state/locks/verify-$(printf '%s' "$REPO" | cksum | cut -d' ' -f1)"
mkdir -p "$lockdir"; sleep 30 & holder=$!; echo "$holder" > "$lockdir/pid"
(cd "$REPO" && MYSPEC_GATE_BUDGET_SECONDS=2 bash "$SUITE" >/dev/null 2>&1) &
waiter=$!
sleep 1
expect 0 "$(runs)" "a held stop-gate lock: the suite waits"
kill "$holder" 2>/dev/null; wait "$holder" 2>/dev/null
wait "$waiter"
expect 1 "$(runs)" "a lock whose holder is gone: taken over, the check runs"

# --- the suite reads its inputs after the locks, not before (review of #756)
# What changes while it waits for a stop gate (a check added, a file
# written) is what it runs and stamps.
fixture order '{"checks":[{"name":"files","command":"echo files >> \"$CNT\"; printf \"%s\\n\" \"$MYSPEC_SESSION_FILES\" > ../order.files","required":true}]}'
lockdir="$REPO/.claude/state/locks/verify-$(printf '%s' "$REPO" | cksum | cut -d' ' -f1)"
mkdir -p "$lockdir"; sleep 30 & holder=$!; echo "$holder" > "$lockdir/pid"
(cd "$REPO" && bash "$SUITE" >/dev/null 2>&1) &
waiter=$!
sleep 1.5
jq -c --arg c "$CNT" '.checks += [{name: "second", command: ("echo second >> \"" + $c + "\""), required: true}]' \
  "$REPO/.claude/verification.json" > "$ROOT/order.json" && mv "$ROOT/order.json" "$REPO/.claude/verification.json"
echo late > "$REPO/src/late.ts"
kill "$holder" 2>/dev/null; wait "$holder" 2>/dev/null
wait "$waiter"
expect 1 "$(runs second)" "a check added while the suite waited: it runs"
expect_in "src/late.ts" "$(cat "$ROOT/order.files" 2>/dev/null)" "a file written while the suite waited: exported"
suite >/dev/null
expect 1 "$(runs files)" "the tree it waited for is the one it stamped: reused"
expect 1 "$(runs second)" "the added check: reused"

# --- an entry git is told not to look at cannot be keyed (review of #756) ----
fixture skipwt "$ONE"
suite >/dev/null
git -C "$REPO" update-index --skip-worktree src/a.ts
echo hidden >> "$REPO/src/a.ts"
out=$(suite)
expect 2 "$(runs)" "a file marked skip-worktree and edited: runs again"
expect_in "no verify stamp recorded" "$out" "skip-worktree: no stamp"
git -C "$REPO" update-index --no-skip-worktree src/a.ts
git -C "$REPO" checkout -q -- src/a.ts
suite >/dev/null
expect 2 "$(runs)" "back on the stamped tree, the flag cleared: reused"
git -C "$REPO" update-index --assume-unchanged src/a.ts
echo hidden >> "$REPO/src/a.ts"
suite >/dev/null
expect 3 "$(runs)" "a file marked assume-unchanged and edited: runs again"

# --- the tree key writes no object into the repository (review of #756) ------
fixture objects "$ONE"
loose() { git -C "$REPO" count-objects -v | sed -n 's/^count: //p'; }
before=$(loose)
head -c 3000000 /dev/urandom > "$REPO/src/big.bin"
echo edit >> "$REPO/src/a.ts"
suite >/dev/null
suite >/dev/null
expect "$before" "$(loose)" "a run over an edit and a large untracked file: no new loose object"
expect 1 "$(runs)" "the large untracked file: keyed, reused"
fi  # part 3

if part 4; then
# --- any nested repository with uncommitted content cannot be keyed ----------
# A gitlink moved to another commit, clean: no check is reused across it,
# not even one whose paths cover the nested checkout (vendor/lib/** does not
# match the gitlink path vendor/lib).
fixture bump '{"checks":[{"name":"lib","command":"echo lib >> \"$CNT\"","required":true,"paths":["vendor/lib/**"]}]}'
git init -q -b main "$REPO/vendor/lib"
git -C "$REPO/vendor/lib" config user.email t@t; git -C "$REPO/vendor/lib" config user.name t
echo v > "$REPO/vendor/lib/v.ts"; git -C "$REPO/vendor/lib" add -A; git -C "$REPO/vendor/lib" commit -q -m v
git -C "$REPO" add vendor/lib 2>/dev/null; git -C "$REPO" commit -q -m gitlink
suite >/dev/null
echo v2 >> "$REPO/vendor/lib/v.ts"; git -C "$REPO/vendor/lib" commit -q -am v2
git -C "$REPO" add vendor/lib; git -C "$REPO" commit -q -m bump
out=$(suite)
expect 2 "$(runs lib)" "a gitlink bumped to a new commit: a check with paths under it runs again"

# A plain clone committed as a gitlink, with no .gitmodules.
fixture gitlink "$ONE"
git init -q -b main "$REPO/vendor/lib"
git -C "$REPO/vendor/lib" config user.email t@t; git -C "$REPO/vendor/lib" config user.name t
echo v > "$REPO/vendor/lib/v.ts"; git -C "$REPO/vendor/lib" add -A; git -C "$REPO/vendor/lib" commit -q -m v
git -C "$REPO" add vendor/lib 2>/dev/null; git -C "$REPO" commit -q -m gitlink
suite >/dev/null
suite >/dev/null
expect 1 "$(runs)" "a clean gitlink: keyed, reused"
echo dirty >> "$REPO/vendor/lib/v.ts"
out=$(suite)
expect 2 "$(runs)" "a dirty gitlink without .gitmodules: runs"
expect_in "no verify stamp recorded" "$out" "a dirty gitlink: no stamp"
git -C "$REPO/vendor/lib" checkout -q -- v.ts
echo new > "$REPO/vendor/lib/untracked.ts"
suite >/dev/null
expect 3 "$(runs)" "an untracked file in a gitlink: runs"
# An untracked embedded repository counts the same.
fixture embedded "$ONE"
git init -q -b main "$REPO/tools"
git -C "$REPO/tools" config user.email t@t; git -C "$REPO/tools" config user.name t
echo t > "$REPO/tools/t.ts"; git -C "$REPO/tools" add -A; git -C "$REPO/tools" commit -q -m t
suite >/dev/null
suite >/dev/null
expect 1 "$(runs)" "a clean untracked embedded repository: keyed, reused"
echo dirty >> "$REPO/tools/t.ts"
suite >/dev/null
expect 2 "$(runs)" "a dirty untracked embedded repository: runs"
fi  # part 4

if part 3; then
# --- a submodule with uncommitted content cannot be keyed ---------------------
fixture super "$ONE"
SUB="$ROOT/sub-origin"
git init -q -b main "$SUB"; git -C "$SUB" config user.email t@t; git -C "$SUB" config user.name t
echo s > "$SUB/s.ts"; git -C "$SUB" add -A; git -C "$SUB" commit -q -m s
git -C "$REPO" -c protocol.file.allow=always submodule add -q "$SUB" mod >/dev/null 2>&1
git -C "$REPO" commit -q -m sub
suite >/dev/null
suite >/dev/null
expect 1 "$(runs)" "a clean submodule: keyed, reused"
echo dirty >> "$REPO/mod/s.ts"
out=$(suite)
expect 2 "$(runs)" "a dirty submodule: runs"
expect_in "no verify stamp recorded" "$out" "a dirty submodule: no stamp"
suite >/dev/null
expect 3 "$(runs)" "a dirty submodule: never reused"

# --- non-ASCII paths are listed unquoted (review of #756) --------------------
fixture utf '{"checks":[{"name":"src","command":"echo src >> \"$CNT\"; printf \"%s\\n\" \"$MYSPEC_SESSION_FILES\" > ../utf.files","required":true,"paths":["src/**"]}]}'
suite >/dev/null
echo new > "$REPO/src/zażółć.ts"
suite >/dev/null
expect 2 "$(runs src)" "a non-ASCII file under src/: the src/** check runs again"
expect_in "src/zażółć.ts" "$(cat "$ROOT/utf.files")" "MYSPEC_SESSION_FILES: a non-ASCII name unquoted"

# --- a relative --log is the caller's, not --root's ---------------------------
fixture rellog "$ONE"
mkdir -p "$ROOT/caller"
out=$(cd "$ROOT/caller" && bash "$SUITE" --root ../rellog --log suite.log 2>&1); rc=$?
expect 0 "$rc" "--root with a relative --log: exit 0"
expect 1 "$([ -s "$ROOT/caller/suite.log" ] && echo 1 || echo 0)" "--root with a relative --log: the log is in the caller's directory"
expect 0 "$([ -e "$REPO/suite.log" ] && echo 1 || echo 0)" "--root with a relative --log: nothing is written in the checkout"
expect 1 "$(count "$REPO/.claude/state/verify-stamps" '*.json')" "--root with a relative --log: a stamp is recorded"

# --- a failure's output reaches the terminal without --log --------------------
fixture tail '{"checks":[{"name":"loud","command":"echo first-line; echo the-real-error; exit 3","required":true}]}'
out=$(suite)
expect_in "the-real-error" "$out" "no --log: a failed check's output is printed"
out=$(suite --log "$ROOT/tail.log")
expect_in "output in $ROOT/tail.log" "$out" "--log: the failure points to the log"

# --- a signal kills the running check's group and runs its cleanup -----------
fixture sig '{"checks":[{"name":"slow","command":"echo slow >> \"$CNT\"; sleep 300 & echo $! > ../sig.child; sleep 301","required":true,"cleanup":"echo \"$MYSPEC_CHECK_RUN_ID\" > ../sig.cleanup"}]}'
(cd "$REPO" && exec bash "$SUITE" > "$ROOT/sig.out" 2>&1) &
spid=$!
for _ in 1 2 3 4 5 6 7 8 9 10; do [ -s "$ROOT/sig.child" ] && break; sleep 1; done
kill -TERM "$spid"
wait "$spid"; rc=$?
expect 143 "$rc" "TERM: exit 143"
child=$(cat "$ROOT/sig.child" 2>/dev/null || echo 0)
sleep 1
if kill -0 "$child" 2>/dev/null; then fail "TERM: the check's background worker was left running"; kill "$child"; else ok; fi
expect_in "myspec-suite-" "$(cat "$ROOT/sig.cleanup" 2>/dev/null)" "TERM: the check's cleanup ran with its run id"
expect 0 "$(count "$REPO/.claude/state/verify-stamps" '*')" "TERM: no stamp recorded"
expect 0 "$(count "$REPO/.claude/state/locks" 'suite-*')" "TERM: the suite lock is released"

# --- the suite holds its own lock, not the stop gate's ------------------------
fixture ownlock '{"checks":[{"name":"wait","command":"sleep 3","required":true}]}'
(cd "$REPO" && bash "$SUITE" >/dev/null 2>&1) &
spid=$!
sleep 1.5
expect 1 "$(count "$REPO/.claude/state/locks" 'suite-*')" "a running suite holds the suite lock"
expect 0 "$(count "$REPO/.claude/state/locks" 'verify-*')" "a running suite does not hold the stop gate's lock"
wait "$spid"

# --- a linked worktree without the config uses its main checkout's (R3a) ----
fixture wtcfg "$ONE"
WT="$ROOT/wtcfg-wt"
git -C "$REPO" worktree add -q -b nocfg "$WT"
git -C "$WT" rm -q .claude/verification.json && git -C "$WT" commit -q -m "no config"
out=$(cd "$WT" && bash "$SUITE" 2>&1); rc=$?
expect 0 "$rc" "a linked worktree without verification.json: exit 0"
expect 1 "$(runs)" "a linked worktree without verification.json: the main checkout's checks run"
expect_in "passed  count" "$out" "a linked worktree without verification.json: prints the pass"

# --- each check's time, and a slow one (docs/health-watch.md) ------------------
# A date on PATH that is ahead by the seconds in $ROOT/skew, which the check
# sets: a slow check without the wait.
mkdir -p "$ROOT/clock"
printf '#!/bin/sh\n[ "$*" = +%%s ] || exec %s "$@"\necho $(( $(%s +%%s) + $(cat "%s/skew") ))\n' \
  "$(type -P date)" "$(type -P date)" "$ROOT" > "$ROOT/clock/date"
chmod +x "$ROOT/clock/date"
timed() {  # timed <seconds the check takes> -> out
  echo 0 > "$ROOT/skew"; echo "$1" > "$ROOT/takes"
  out=$(PATH="$ROOT/clock:$PATH" suite)
}
fixture timed "{\"checks\":[{\"name\":\"nap\",\"command\":\"cat $ROOT/takes > $ROOT/skew; exit 1\",\"required\":true}]}"
LEDGER="$REPO/.claude/state/slow-checks.tsv"
timed 200
[[ "$out" =~ failed\ \ nap\ \(exit\ 1\)\ after\ 20[0-9]s ]] && ok || fail "a check is printed with its time (got: $out)"
case "$out" in *'slow    '*) fail "a first slow run is not called slow (got: $out)" ;; *) ok ;; esac
grep -qE $'\tms=20[0-9]000\texit=1\tvia=suite\t' "$LEDGER" && ok || fail "the check's time is in the ledger (got: $(cat "$LEDGER"))"
timed 200
expect_in "slow    nap: 3m 2" "$out" "a second slow run is called slow"
expect_in "after 1 earlier slow run(s) in the last 7 days" "$out" "with the runs before it"
# Three passing runs of 20 s: 50 s is a clear change, 25 s is not.
KEY=$(awk -F '\t' '{ print $3; exit }' "$LEDGER")
: > "$LEDGER"
for _ in 1 2 3; do printf 'check\t%s\t%s\tms=20000\texit=0\tvia=suite\tsession=\tagent=\tbranch=x\t.\n' "$(date +%s)" "$KEY" >> "$LEDGER"; done
timed 25
case "$out" in *'slow    '*) fail "a small change is not called slow (got: $out)" ;; *) ok ;; esac
timed 50
expect_in "times its usual 20s (median of 3 earlier passing runs)" "$out" "a check much slower than its history is called slow"
printf '{"feedback":{"healthWatch":false}}\n' > "$REPO/.myspec.json"; rm "$LEDGER"
timed 50
[ ! -e "$LEDGER" ] && ok || fail "healthWatch false: no ledger"

# --- usage ------------------------------------------------------------------
fixture nocfg "$ONE"
rm "$REPO/.claude/verification.json"
out=$(suite); rc=$?
expect 0 "$rc" "no verification.json: exit 0"
expect_in "nothing to run" "$out" "no verification.json: says so"
out=$(cd "$ROOT" && bash "$SUITE" --bogus 2>&1); rc=$?
expect 2 "$rc" "an unknown option: exit 2"
fi  # part 3


printf '%s passed, %s failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
