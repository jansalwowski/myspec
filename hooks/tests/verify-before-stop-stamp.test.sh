#!/usr/bin/env bash
# End-to-end fixture for the verify stamp at the stop gate (docs/stop-gate.md
# R17, #749), and for the SubagentStop gate during a feature-implement run
# (R16, R6). Each check appends a line to a counter file, so every case counts
# real runs of the suite.
#
# A lib/verify-suite.sh run that passed every required check stands for the
# stop's run when no code write of the session came at or after its start: the
# stop runs nothing and says so. A later code write, a failed suite, a check
# added since, or a code file the run never saw makes the stop run the checks.
# While the implement marker is set, a subagent's stop runs no check and
# leaves its writes armed for the parent.
#
# Usage: verify-before-stop-stamp.test.sh [path-to-hook]

# shellcheck disable=SC2016 # $CNT in a check command is filled in by fixture
set -uo pipefail
# shellcheck source=lib/tests/parts.sh
. "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../lib/tests" && pwd)/parts.sh"
parts "1 2 3 4 5" "$@"
# hooks/tests/no-jq-stop-gate.test.sh runs this suite again with jq hidden from the hook.
# shellcheck source=lib/tests/hide-jq.sh
. "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../lib/tests" && pwd)/hide-jq.sh"
hide_jq_from_hooks

HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
HOOK="${1:-$HERE/../verify-before-stop.sh}"
export CLAUDE_PLUGIN_ROOT="${CLAUDE_PLUGIN_ROOT:-$(cd "$(dirname "$HOOK")/.." && pwd)}"
SUITE="$CLAUDE_PLUGIN_ROOT/lib/verify-suite.sh"

TMP_BASE=$(cd "${TMPDIR:-/tmp}" && pwd -P)
ROOT=$(mktemp -d "$TMP_BASE/vbs-stamp.XXXXXX")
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

# fixture <name> <checks json> [main] -> REPO (on a feature branch off main,
# or on main itself with a third argument), CNT (the counter the checks
# append to: $CNT in a command), S (a session id) and EVENTS (its file).
fixture() {
  REPO="$ROOT/$1"
  CNT="$ROOT/$1.count"
  S="stamp-$1-$$"
  EVENTS="$REPO/.claude/state/sessions/$S.tsv"
  : > "$CNT"
  mkdir -p "$REPO/.claude/state/sessions" "$REPO/src"
  git init -q -b main "$REPO"
  git -C "$REPO" config user.email t@t
  git -C "$REPO" config user.name t
  printf '%s\n' "${2//\$CNT/$CNT}" > "$REPO/.claude/verification.json"
  printf '.claude/state/\n' > "$REPO/.gitignore"
  echo one > "$REPO/src/a.ts"
  git -C "$REPO" add -A
  git -C "$REPO" commit -q -m init
  [ -n "${3:-}" ] || git -C "$REPO" checkout -q -b feature
}
runs() { grep -c "^${1:-}" "$CNT" 2>/dev/null || true; }
NOW=$(date +%s)
# wrote <rel> <at> [agent]: a code write in REPO dated <at>, as
# mark-code-changed.sh records it (an explicit date keeps the order exact).
wrote() {
  echo "$2" >> "$REPO/$1"
  git -C "$REPO" add -A && git -C "$REPO" commit -q -m "$1 $2"
  event write "$2" "root=$REPO" "rel=$1" kind=code ${3:+"agent=$3"}
}
# event <type> <at> [key=value...]: one event line, as lib/session-event.sh
# writes it (values here hold no tab, newline or backslash).
event() {
  local line="$1	$2" kv
  shift 2
  for kv in "$@"; do line="$line	$kv"; done
  printf '%s\t.\n' "$line" >> "$EVENTS"
}
suite() { (cd "$REPO" && with_jq bash "$SUITE" >/dev/null 2>&1); }
stamp_at() { jq -r '.at' "$REPO"/.claude/state/verify-stamps/*.json; }
# stop [agent] -> the hook's JSON output
stop() {
  jq -nc --arg s "$S" --arg c "$REPO" --arg a "${1:-}" \
    '{session_id: $s, cwd: $c, stop_hook_active: false}
     + (if $a == "" then {hook_event_name: "Stop"} else {hook_event_name: "SubagentStop", agent_id: $a, agent_type: "general-purpose"} end)' \
    | bash "$HOOK" 2>/dev/null
}
decision() { printf '%s' "$1" | jq -r '.decision'; }
verified() { grep -c '^verified	' "$EVENTS" 2>/dev/null || true; }

# wrote_file <rel> [at]: a non-code write of the session, committed or not.
wrote_file() {
  mkdir -p "$(dirname "$REPO/$1")"; echo "${2:-x}" >> "$REPO/$1"
  event write "$(date +%s)" "root=$REPO" "rel=$1" kind=file
}
suite_out() { (cd "$REPO" && with_jq bash "$SUITE" 2>&1); }

ONE='{"checks":[{"name":"count","command":"echo count >> \"$CNT\"","required":true}]}'

if part 1; then
# --- a suite run after the last code write stands for the stop's run ---------
fixture reuse "$ONE"
wrote src/a.ts $((NOW - 100))
suite
expect 1 "$(runs)" "verify-suite: the check runs once"
out=$(stop)
expect approve "$(decision "$out")" "stop after a green suite: approves"
expect 1 "$(runs)" "stop after a green suite: the check is not run again"
expect_in "Suite reused" "$(printf '%s' "$out" | jq -r '.systemMessage // ""')" "stop after a green suite: says it reused the run"
expect 1 "$(verified)" "stop after a green suite: records verified"
# A later code write re-arms the gate, and the stamp no longer covers it.
wrote src/b.ts "$(date +%s)"
out=$(stop)
expect 2 "$(runs)" "a code write after the suite: the stop runs the check"
expect_in "passed" "$(printf '%s' "$out" | jq -r '.systemMessage // "passed"')" "a code write after the suite: approves on its own run"

# --- a write in the same second as the run's start is not covered ------------
fixture second "$ONE"
wrote src/a.ts $((NOW - 100))
suite
event write "$(stamp_at)" "root=$REPO" rel=src/a.ts kind=code
stop >/dev/null
expect 2 "$(runs)" "a code write dated the run's start second: the stop runs the check"

# --- a failed suite is never reused ---------------------------------------------
fixture red '{"checks":[{"name":"red","command":"echo red >> \"$CNT\"; exit 1","required":true}]}'
wrote src/a.ts $((NOW - 100))
suite
out=$(stop)
expect 2 "$(runs)" "a failed suite: the stop runs the check"
expect block "$(decision "$out")" "a failed suite: the stop blocks"

# --- a required check the suite did not pass runs ------------------------------
fixture added "$ONE"
wrote src/a.ts $((NOW - 100))
suite
jq -c --arg c "$CNT" '.checks += [{name: "second", command: ("echo second >> \"" + $c + "\""), required: true}]' \
  "$REPO/.claude/verification.json" > "$ROOT/v.json" && mv "$ROOT/v.json" "$REPO/.claude/verification.json"
stop >/dev/null
expect 1 "$(runs second)" "a check added after the suite: the stop runs it"
expect 2 "$(runs count)" "a check added after the suite: the whole checkout's checks run"

# --- a code file the session renamed (git mv) or deleted ---------------------
fixture renamed "$ONE"
wrote src/old.ts $((NOW - 100))
git -C "$REPO" mv src/old.ts src/new.ts && git -C "$REPO" commit -q -m mv
event write $((NOW - 90)) "root=$REPO" rel=src/new.ts kind=code
event write $((NOW - 90)) "root=$REPO" rel=src/old.ts kind=code
suite
out=$(stop)
expect 1 "$(runs)" "a code file the session renamed with git mv: the stop reuses the suite"
expect_in "Suite reused" "$(printf '%s' "$out" | jq -r '.systemMessage // ""')" "a renamed file: says it reused the run"

# --- a code file the suite never saw (committed on the default branch) -------
fixture onmain "$ONE" main
wrote src/a.ts $((NOW - 100))
suite
stop >/dev/null
expect 2 "$(runs)" "a session file outside the suite's file list: the stop runs the check"

# --- part of the session's work merged into the remote default branch (#936) -
# upstream <name>: the fixture with an origin remote whose HEAD is main.
upstream() {
  fixture "$1" "$ONE"
  git clone -q --bare "$REPO" "$ROOT/$1.git"
  git -C "$ROOT/$1.git" symbolic-ref HEAD refs/heads/main
  git -C "$REPO" remote add origin "$ROOT/$1.git"
  git -C "$REPO" fetch -q origin
  git -C "$REPO" remote set-head origin main
}
# land <name> <squash|merge>: the branch lands on origin/main, and the branch
# merges that.
land() {
  local up="$ROOT/$1.up"
  git clone -q -b main "$ROOT/$1.git" "$up"
  git -C "$up" config user.email t@t
  git -C "$up" config user.name t
  git -C "$up" fetch -q "$REPO" feature
  if [ "$2" = squash ]; then
    git -C "$up" merge -q --squash FETCH_HEAD >/dev/null
    git -C "$up" commit -q -m "part one"
  else
    git -C "$up" merge -q --no-ff -m "part one" FETCH_HEAD
  fi
  git -C "$up" push -q origin main
  git -C "$REPO" fetch -q origin
  git -C "$REPO" merge -q -m sync origin/main >/dev/null
}
for how in squash merge; do
  upstream "land-$how"
  wrote src/a.ts $((NOW - 100))
  land "land-$how" "$how"
  wrote src/b.ts $((NOW - 50))
  suite
  out=$(stop)
  expect 1 "$(runs)" "part one landed upstream ($how): the stop reuses the suite"
  expect_in "Suite reused" "$(printf '%s' "$out" | jq -r '.systemMessage // ""')" "part one landed upstream ($how): says it reused the run"
done
# No origin/HEAD (an older git, a remote added by hand): origin/main is the
# base all the same. Deleted after land, whose fetch would write it again.
upstream land-nohead
wrote src/a.ts $((NOW - 100))
land land-nohead squash
git -C "$REPO" remote set-head origin -d
wrote src/b.ts $((NOW - 50))
suite
stop >/dev/null
expect 1 "$(runs)" "part one landed upstream, no origin/HEAD: the stop reuses the suite"
# Everything landed: the suite's file list was empty, so a per-file check
# passed over nothing.
upstream land-all
wrote src/a.ts $((NOW - 100))
land land-all squash
suite
stop >/dev/null
expect 2 "$(runs)" "all of the session's work landed upstream: the stop runs the check"
# A code file git ignores is in no list and not on the base either.
upstream land-ignored
printf 'gen.ts\n' >> "$REPO/.gitignore"
wrote src/a.ts $((NOW - 100))
land land-ignored squash
echo x > "$REPO/src/gen.ts"
event write $((NOW - 60)) "root=$REPO" rel=src/gen.ts kind=code
wrote src/b.ts $((NOW - 50))
suite
stop >/dev/null
expect 2 "$(runs)" "part one landed, an ignored code file the suite never saw: the stop runs the check"
# A local default branch: work can reach it with no check having seen it.
fixture land-local "$ONE"
wrote src/a.ts $((NOW - 100))
git -C "$REPO" checkout -q main
git -C "$REPO" merge -q --squash feature >/dev/null
git -C "$REPO" commit -q -m "part one"
git -C "$REPO" checkout -q feature
git -C "$REPO" merge -q -m sync main
wrote src/b.ts $((NOW - 50))
suite
stop >/dev/null
expect 2 "$(runs)" "part one squashed into a local default branch: the stop runs the check"
# The same with a local branch named origin/main, which git resolves too.
fixture land-lookalike "$ONE"
wrote src/a.ts $((NOW - 100))
git -C "$REPO" branch origin/main
wrote src/b.ts $((NOW - 50))
suite
stop >/dev/null
expect 2 "$(runs)" "a local branch named origin/main: the stop runs the check"
# A direct push lands a file as a merge does: it is not asked for.
upstream land-push
wrote src/a.ts $((NOW - 100))
git -C "$REPO" update-ref refs/remotes/origin/main HEAD
wrote src/b.ts $((NOW - 50))
suite
stop >/dev/null
expect 1 "$(runs)" "part one pushed straight to the remote default branch: the stop reuses the suite"
# A stamp refused for another reason (a later code write): git is not asked
# what landed.
wrote src/c.ts "$(($(date +%s) + 5))"
GIT_TRACE="$ROOT/trace" stop >/dev/null
expect 2 "$(runs)" "a code write after the suite, part one landed: the stop runs the check"
expect 0 "$(grep -c 'ls-tree' "$ROOT/trace")" "a code write after the suite: no look at what landed"
fi  # part 1

if part 2; then
# --- SubagentStop during a feature-implement run --------------------------------
fixture marker "$ONE"
event implement "$NOW" state=start
wrote src/a.ts $((NOW - 100)) t1
out=$(stop t1)
expect approve "$(decision "$out")" "subagent stop under the marker: approves"
expect 0 "$(runs)" "subagent stop under the marker: runs no check"
expect 1 "$(grep -c '^agent-stop	' "$EVENTS")" "subagent stop under the marker: records agent-stop"
expect 0 "$(verified)" "subagent stop under the marker: records no verified, its writes stay armed"
# The barrier's suite after that write: the parent's stop reuses it.
suite
expect 1 "$(runs)" "barrier suite: runs once"
event implement "$NOW" state=stop
out=$(stop)
expect 1 "$(runs)" "parent stop after the barrier suite, marker gone: reuses it"
expect_in "Suite reused" "$(printf '%s' "$out" | jq -r '.systemMessage // ""')" "parent stop after the barrier suite: says it reused the run"
# With no suite, the parent's stop under the marker leaves a checkout only
# subagents armed to the barrier (R6); once the marker is gone it verifies it.
fixture marker2 "$ONE"
event implement "$NOW" state=start
wrote src/a.ts $((NOW - 100)) t1
stop t1 >/dev/null
out=$(stop)
expect 0 "$(runs)" "parent stop under the marker, only subagent writes: runs no check"
expect_in "wait for the controller's barrier suite" "$(printf '%s' "$out" | jq -r '.systemMessage // ""')" "parent stop under the marker: says the checks wait for the barrier"
expect 0 "$(verified)" "parent stop under the marker: the checkout stays armed"
event implement "$NOW" state=stop
stop >/dev/null
expect 1 "$(runs)" "parent stop after the marker is gone: runs the subagent's armed checkout"
# No marker: the subagent's own stop still runs its checks (R16).
fixture nomarker "$ONE"
wrote src/a.ts $((NOW - 100)) t1
stop t1 >/dev/null
expect 1 "$(runs)" "subagent stop without the marker: runs the checks"

# --- the tree must still be the one the suite passed on (review of #756) ----
# A merge or a pull changes the tree without a write of this session.
fixture merged "$ONE"
wrote src/a.ts $((NOW - 100))
suite
# A colleague's branch off feature, merged in: the base ref stays the same.
git -C "$REPO" checkout -q -b colleague
echo upstream > "$REPO/src/upstream.ts"; git -C "$REPO" add -A; git -C "$REPO" commit -q -m upstream
git -C "$REPO" checkout -q feature
git -C "$REPO" merge -q --ff-only colleague
out=$(stop)
expect 2 "$(runs)" "a merge after the suite (no session write, same base): the stop runs the check"
# A pull that moves the base (main merged in) runs it too.
fixture pulled "$ONE"
wrote src/a.ts $((NOW - 100))
suite
git -C "$REPO" checkout -q main
echo upstream > "$REPO/src/upstream.ts"; git -C "$REPO" add -A; git -C "$REPO" commit -q -m upstream
git -C "$REPO" checkout -q feature
git -C "$REPO" merge -q --no-edit main
stop >/dev/null
expect 2 "$(runs)" "main merged in after the suite: the stop runs the check"
fi  # part 2

if part 3; then
# --- only a change under ${aiDir}/ keeps the stamp (review of #756) --------
# A plan checkbox and a log line after the barrier (feature-implement step
# 5a, completion): the checkpoint's suite and the stop reuse the run.
fixture plan "$ONE"
wrote src/a.ts $((NOW - 100))
suite
wrote_file .ai/features/f/implementation-plan.md "- [x] task 1"
wrote_file .ai/features/f/implementation-log.md "task 1 done"
expect_in "reused  count" "$(suite_out)" "a plan edit under aiDir after the barrier: the checkpoint's suite reuses the check"
expect 1 "$(runs)" "a plan edit under aiDir after the barrier: the suite runs nothing"
git -C "$REPO" add -A && git -C "$REPO" commit -q -m plan
expect_in "reused  count" "$(suite_out)" "the plan edit committed: the completion suite reuses the check"
out=$(stop)
expect 1 "$(runs)" "a plan edit under aiDir after the suite: the stop reuses the run"
expect_in "Suite reused" "$(printf '%s' "$out" | jq -r '.systemMessage // ""')" "a plan edit under aiDir: the stop says it reused the run"
# The same under the aiDir .myspec.json names.
fixture plan2 "$ONE"
printf '{"aiDir": "./spec/"}\n' > "$REPO/.myspec.json"
git -C "$REPO" add -A && git -C "$REPO" commit -q -m cfg
wrote src/a.ts $((NOW - 100))
suite
wrote_file spec/features/f/implementation-plan.md "- [x] task 1"
stop >/dev/null
expect 1 "$(runs)" "a plan edit under a configured aiDir: the stop reuses the run"
fixture plan3 "$ONE"
printf '{"aiDir": "spec"}\n' > "$REPO/.myspec.json"
git -C "$REPO" add -A && git -C "$REPO" commit -q -m cfg
wrote src/a.ts $((NOW - 100))
suite
wrote_file .ai/features/f/implementation-plan.md "- [x] task 1"
stop >/dev/null
expect 2 "$(runs)" "an edit under .ai/ when aiDir is spec/: the stop runs the check"
# A gitlink under aiDir moved to another commit: no check is reused across it.
fixture aigitlink "$ONE"
git init -q -b main "$REPO/.ai/tools"
git -C "$REPO/.ai/tools" config user.email t@t; git -C "$REPO/.ai/tools" config user.name t
echo t > "$REPO/.ai/tools/t.md"; git -C "$REPO/.ai/tools" add -A; git -C "$REPO/.ai/tools" commit -q -m t
git -C "$REPO" add .ai/tools 2>/dev/null; git -C "$REPO" commit -q -m tools
wrote src/a.ts $((NOW - 100))
suite
echo t2 >> "$REPO/.ai/tools/t.md"; git -C "$REPO/.ai/tools" commit -q -am t2
git -C "$REPO" add .ai/tools; git -C "$REPO" commit -q -m bump
stop >/dev/null
expect 2 "$(runs)" "a gitlink under aiDir bumped after the suite: the stop runs the check"
# A doc outside aiDir, though the session wrote it and it is not code: runs.
fixture docs "$ONE"
wrote src/a.ts $((NOW - 100))
suite
wrote_file docs/review.md review
stop >/dev/null
expect 2 "$(runs)" "a doc outside aiDir this session wrote after the suite: the stop runs the check"
# A git-ignored file the session wrote after the suite is in no tree key, but
# the checks may read it: the stop runs them.
fixture envtest "$ONE"
printf '.env.test\n' >> "$REPO/.gitignore"; git -C "$REPO" add -A; git -C "$REPO" commit -q -m ignore
wrote src/a.ts $((NOW - 100))
suite
wrote_file .env.test 'API_URL=x'
stop >/dev/null
expect 2 "$(runs)" "an ignored .env.test this session wrote after the suite: the stop runs the check"
# A tsconfig.json or package.json the session wrote after the suite (not code
# to the gate): the stop and the next suite run the checks.
fixture tsconfig "$ONE"
wrote src/a.ts $((NOW - 100))
suite
wrote_file tsconfig.json '{"strict": true}'
stop >/dev/null
expect 2 "$(runs)" "a tsconfig.json this session wrote after the suite: the stop runs the check"
fixture pkg "$ONE"
wrote src/a.ts $((NOW - 100))
suite
wrote_file package.json '{"name": "x"}'
expect_in "passed  count" "$(suite_out)" "a package.json written after the suite: the next suite runs the check"
expect 2 "$(runs)" "a package.json written after the suite: the suite reran it"
# An aiDir change no session wrote (a colleague's plan edit) keeps the stamp.
fixture docs2 "$ONE"
wrote src/a.ts $((NOW - 100))
suite
mkdir -p "$REPO/.ai"; echo note > "$REPO/.ai/notes.md"
git -C "$REPO" add -A && git -C "$REPO" commit -q -m note
stop >/dev/null
expect 1 "$(runs)" "an aiDir change that is not this session's write: reused"
# A code file under aiDir (a script, not a doc) runs the checks.
fixture aicode "$ONE"
wrote src/a.ts $((NOW - 100))
suite
mkdir -p "$REPO/.ai/scripts"; echo 'echo sync' > "$REPO/.ai/scripts/sync.sh"
git -C "$REPO" add -A && git -C "$REPO" commit -q -m sync
stop >/dev/null
expect 2 "$(runs)" "a code file under aiDir changed after the suite: the stop runs the check"
# A check whose paths match the aiDir change runs again (R11).
fixture aipaths '{"checks":[{"name":"count","command":"echo count >> \"$CNT\"","required":true,"paths":["src/**",".ai/**"]}]}'
wrote src/a.ts $((NOW - 100))
suite
wrote_file .ai/features/f/spec.md spec
stop >/dev/null
expect 2 "$(runs)" "an aiDir change its paths match: the stop runs the check"
fi  # part 3

if part 4; then
# Beside a check the change cannot affect, only the matching one runs again,
# as in verify-suite. An optional check between them keeps the positions
# honest: the reused checks are matched by their place among the required.
MIX='{"checks":[{"name":"docs","command":"echo docs >> \"$CNT\"; ! grep -rq BAD .ai 2>/dev/null","required":true,"paths":[".ai/**"]},{"name":"opt","command":"echo opt >> \"$CNT\"","required":false},{"name":"count","command":"echo count >> \"$CNT\"","required":true},{"name":"src","command":"echo src >> \"$CNT\"","required":true,"paths":["src/**"]}]}'
fixture aimix "$MIX"
wrote src/a.ts $((NOW - 100))
suite
wrote_file .ai/features/f/implementation-plan.md "- [x] task 1"
out=$(stop)
expect approve "$(decision "$out")" "a doc edit one check's paths match: approves"
expect 2 "$(runs docs)" "a doc edit one check's paths match: the stop runs that check"
expect 1 "$(runs count)" "a doc edit one check's paths match: a check without paths is reused"
expect 1 "$(runs src)" "a doc edit one check's paths match: a check with other paths is reused"
expect 0 "$(runs opt)" "a doc edit one check's paths match: an optional check still never runs"
expect_in "Suite reused in part" "$(printf '%s' "$out" | jq -r '.systemMessage // ""')" "a doc edit one check's paths match: says what it reused"
expect 1 "$(verified)" "a doc edit one check's paths match: records verified"
# The check that runs again still blocks when it fails.
fixture aimixred "$MIX"
wrote src/a.ts $((NOW - 100))
suite
wrote_file .ai/features/f/spec.md BAD
out=$(stop)
expect block "$(decision "$out")" "a doc edit that breaks the matching check: the stop blocks"
expect 1 "$(runs count)" "a doc edit that breaks the matching check: the other check is reused"
# A code write after the suite reuses nothing, the doc edit beside it or not.
fixture aimixcode "$MIX"
wrote src/a.ts $((NOW - 100))
suite
wrote_file .ai/features/f/spec.md spec
wrote src/b.ts "$(date +%s)"
stop >/dev/null
expect 2 "$(runs count)" "a doc edit and a code write after the suite: the stop runs every check"
# The matching check rewrites code (codegen fed by a doc): the tree is no
# longer the one the reused checks passed on, so they run after it.
fixture aigen '{"checks":[{"name":"count","command":"echo count >> \"$CNT\"; ! grep -q BAD src/gen.ts","required":true},{"name":"gen","command":"echo gen >> \"$CNT\"; cat .ai/api.md > src/gen.ts","required":true,"paths":[".ai/**"]}]}'
mkdir -p "$REPO/.ai"; echo ok > "$REPO/.ai/api.md"; echo ok > "$REPO/src/gen.ts"
wrote src/a.ts $((NOW - 100))
suite
wrote_file .ai/api.md BAD
out=$(stop)
expect 2 "$(runs gen)" "a doc edit that regenerates code: the stop runs the generator"
expect 2 "$(runs count)" "a doc edit that regenerates code: the reused check runs on the new code"
expect block "$(decision "$out")" "a doc edit that regenerates code: the stop blocks on the new code"
# A doc git ignores is in no tree key: the session's write of it counts all
# the same, beside another doc edit and alone.
IGN='{"checks":[{"name":"local","command":"echo local >> \"$CNT\"","required":true,"paths":[".ai/local/**"]},{"name":"count","command":"echo count >> \"$CNT\"","required":true}]}'
for also in no yes; do
  fixture "aiignored-$also" "$IGN"
  printf '.claude/state/\n.ai/local/\n' > "$REPO/.gitignore"
  wrote src/a.ts $((NOW - 100))
  suite
  wrote_file .ai/local/x.md x
  [ "$also" = no ] || wrote_file .ai/features/f/spec.md spec
  stop >/dev/null
  expect 2 "$(runs local)" "an ignored doc written after the suite (another doc edit: $also): its check runs"
  expect 1 "$(runs count)" "an ignored doc written after the suite (another doc edit: $also): the other check is reused"
done
fi  # part 4

if part 2; then
# --- a task worktree under the checkout is not a nested checkout ------------
# The parallel-task flow: a subagent writes in <main>/.claude/worktrees/t1, the
# controller merges it, removes the worktree and runs the suite.
fixture tasks "$ONE"
printf '.claude/state/\n.claude/worktrees/\n' > "$REPO/.gitignore"
git -C "$REPO" add -A && git -C "$REPO" commit -q -m ignore
TASK="$REPO/.claude/worktrees/t1"
git -C "$REPO" worktree add -q -b feature--t1 "$TASK"
echo task >> "$TASK/src/a.ts"; git -C "$TASK" commit -q -am task
event write $((NOW - 100)) "root=$TASK" rel=src/a.ts kind=code agent=t1
event agent-stop "$NOW" agent=t1
git -C "$REPO" merge -q --ff-only feature--t1
git -C "$REPO" worktree remove "$TASK"
wrote src/b.ts $((NOW - 90))
suite
stop >/dev/null
expect 1 "$(runs)" "a task worktree's writes under the checkout: the merged tree's suite is reused"
# A plain clone nested in the checkout is another repository: its code
# write after the suite runs the checks.
fixture nested "$ONE"
wrote src/a.ts $((NOW - 100))
git init -q -b main "$REPO/vendor/lib"
printf 'vendor/\n.claude/state/\n' > "$REPO/.gitignore"; git -C "$REPO" add -A; git -C "$REPO" commit -q -m vendor
suite
event write "$(( $(stamp_at) + 1 ))" "root=$REPO/vendor/lib" rel=x.ts kind=code
stop >/dev/null
expect 2 "$(runs)" "a code write in a nested clone after the suite: the stop runs the check"

# --- under the marker, task worktrees only subagents armed wait for the barrier (R6)
# taskwts <name> -> REPO with three task worktrees, each armed by a stopped
# subagent's code write; the check counts per worktree.
taskwts() {
  fixture "$1" '{"checks":[{"name":"count","command":"echo \"count $(basename \"$PWD\")\" >> \"$CNT\"","required":true}]}'
  printf '.claude/state/\n.claude/worktrees/\n' > "$REPO/.gitignore"
  git -C "$REPO" add -A && git -C "$REPO" commit -q -m ignore
  for t in t1 t2 t3; do
    git -C "$REPO" worktree add -q -b "feature--$t" "$REPO/.claude/worktrees/$t"
    event write $((NOW - 100)) "root=$REPO/.claude/worktrees/$t" rel=src/a.ts kind=code "agent=$t"
    event agent-stop "$NOW" "agent=$t"
  done
}
taskwts tw
event implement "$NOW" state=start
out=$(stop)
expect 0 "$(runs)" "three task worktrees only subagents armed, under the marker: no check runs"
expect 3 "$(printf '%s' "$out" | jq -r '.systemMessage // ""' | grep -o "wait for the controller's barrier suite" | wc -l | tr -d ' ')" "under the marker: one barrier note per task worktree"
expect 0 "$(verified)" "under the marker: the task worktrees stay armed"
# A write of the controller itself in one of them: that one runs.
event write "$NOW" "root=$REPO/.claude/worktrees/t2" rel=src/b.ts kind=code
stop >/dev/null
expect 1 "$(runs)" "under the marker, a task worktree the controller wrote in: its checks run"
expect 1 "$(runs 'count t2')" "under the marker: only that worktree's checks run"
# Without the marker the checks run in every armed task worktree.
taskwts tw2
stop >/dev/null
expect 3 "$(runs)" "three task worktrees without the marker: the checks run in each"

# --- the stop gate hands the file list the same way as verify-suite ------
fixture gatefiles '{"checks":[{"name":"gf","command":"echo \"${MYSPEC_SESSION_FILES-UNSET}\" > \"$CNT.var\"; wc -l < \"$MYSPEC_SESSION_FILES_FILE\" | tr -d \" \" > \"$CNT.count\"","required":true}]}'
wrote src/a.ts $((NOW - 100))
stop >/dev/null
expect "src/a.ts" "$(cat "$CNT.var")" "the gate: a small list in MYSPEC_SESSION_FILES"
expect 1 "$(cat "$CNT.count")" "the gate: the same list in MYSPEC_SESSION_FILES_FILE"
fixture gatebig '{"checks":[{"name":"gf","command":"printf \"%s\\n\" \"${MYSPEC_SESSION_FILES-UNSET}\" | head -1 > \"$CNT.var\"; wc -l < \"$MYSPEC_SESSION_FILES_FILE\" | tr -d \" \" > \"$CNT.count\"","required":true}]}'
for i in $(seq 1 4000); do printf 'write\t%s\troot=%s\trel=src/a-rather-long-directory-name/file-%s.ts\tkind=code\t.\n' $((NOW - 100)) "$REPO" "$i"; done >> "$EVENTS"
out=$(stop)
expect 4000 "$(cat "$CNT.count" 2>/dev/null)" "the gate, 4000 files (over 100000 bytes): MYSPEC_SESSION_FILES_FILE holds every path"
expect UNSET "$(cat "$CNT.var" 2>/dev/null)" "the gate, 4000 files: MYSPEC_SESSION_FILES is not set"
expect_in "MYSPEC_SESSION_FILES is not set" "$(printf '%s' "$out" | jq -r '.systemMessage // ""')" "the gate, 4000 files: a note says the list is in the file"

# --- no list reaches jq on its command line (E2BIG: 128 KiB per argument) --
# A jq on PATH that records and refuses any argument over 100000 bytes.
mkdir -p "$ROOT/jqbin"
cat > "$ROOT/jqbin/jq" <<JQ
#!/bin/bash
for a in "\$@"; do
  if [ "\${#a}" -gt 100000 ]; then echo "argument of \${#a} bytes" >> "$ROOT/jq.big"; exit 1; fi
done
exec "$REAL_JQ" "\$@"
JQ
chmod +x "$ROOT/jqbin/jq"
fixture bigargs "$ONE"
mkdir -p "$REPO/src/a-rather-long-directory-name"
for i in $(seq 1 4000); do : > "$REPO/src/a-rather-long-directory-name/file-$i.ts"; done
for i in $(seq 1 4000); do printf 'write\t%s\troot=%s\trel=src/a-rather-long-directory-name/file-%s.ts\tkind=code\t.\n' $((NOW - 100)) "$REPO" "$i"; done >> "$EVENTS"
(cd "$REPO" && PATH="$ROOT/jqbin:$PATH" bash "$SUITE" >/dev/null 2>&1)
out=$(PATH="$ROOT/jqbin:$PATH" stop)
expect 1 "$(runs)" "4000 session files (lists over 200 KB): the stop reuses the suite"
expect "" "$(cat "$ROOT/jq.big" 2>/dev/null)" "4000 session files: no jq argument over 100000 bytes"

# --- "required": "true" is required here too, as run_checks reads it --------
fixture reqstr '{"checks":[{"name":"count","command":"echo count >> \"$CNT\"","required":true},{"name":"red","command":"echo red >> \"$CNT\"; exit 1","required":"true"}]}'
wrote src/a.ts $((NOW - 100))
suite
expect 1 "$(runs red)" "a check with required \"true\" (a string): the suite runs it"
out=$(stop)
expect 2 "$(runs red)" "a failed check with required \"true\": the stop does not reuse the suite"
expect block "$(decision "$out")" "a failed check with required \"true\": the stop blocks"
fi  # part 2

if part 5; then
# --- the stamp path stays inside the stop's budget (R13) ---------------------
# A git that hangs while the tree key builds its index copy (GIT_INDEX_FILE
# set) once slow.on exists: the stop gives up the stamp and runs the checks.
mkdir -p "$ROOT/slowgit"
cat > "$ROOT/slowgit/git" <<GIT
#!/usr/bin/env bash
if [ -n "\${GIT_INDEX_FILE:-}" ] && [ -f "$ROOT/slow.on" ]; then sleep 120; fi
exec "$(command -v git)" "\$@"
GIT
chmod +x "$ROOT/slowgit/git"
fixture slowkey "$ONE"
wrote src/a.ts $((NOW - 100))
suite
touch "$ROOT/slow.on"
start=$(date +%s)
out=$(MYSPEC_GATE_BUDGET_SECONDS=30 PATH="$ROOT/slowgit:$PATH" stop)
took=$(( $(date +%s) - start ))
rm -f "$ROOT/slow.on"
expect 2 "$(runs)" "a tree key slower than the budget: the stop runs the checks"
expect approve "$(decision "$out")" "a tree key slower than the budget: the checks pass"
expect 1 "$(( took < 30 ))" "a tree key slower than the budget: the stop ends within it (took $took s)"
fixture slowkey2 "$ONE"
wrote src/a.ts $((NOW - 100))
suite
touch "$ROOT/slow.on"
start=$(date +%s)
out=$(MYSPEC_GATE_BUDGET_SECONDS=15 PATH="$ROOT/slowgit:$PATH" stop)
took=$(( $(date +%s) - start ))
rm -f "$ROOT/slow.on"
expect 2 "$(runs)" "under 20 s of budget: the stop runs the checks"
expect 1 "$(( took < 5 ))" "under 20 s of budget: no tree key is tried (took $took s)"

# --- a live verify-suite run: the stop blocks instead of colliding ----------
# It may be another session's run, so its start time never matters.
# busy_lock -> a live suite lock in REPO, held by a sleeping process.
busy_lock() {
  lock="$REPO/.claude/state/locks/suite-$(printf '%s' "$REPO" | cksum | cut -d' ' -f1)"
  mkdir -p "$lock"; sleep 600 > /dev/null 2>&1 & holder=$!; echo "$holder" > "$lock/pid"
}
fixture busy "$ONE"
wrote src/a.ts $((NOW - 100))
busy_lock
echo "$((NOW - 50))" > "$lock/start"  # a start file, as an older suite wrote: ignored
start=$(date +%s)
out=$(stop)
expect 0 "$(runs)" "a live verify-suite: the stop runs no check"
expect block "$(decision "$out")" "a live verify-suite started after the last write: the stop blocks"
expect_in "verify-suite.sh is running" "$(printf '%s' "$out" | jq -r '.reason // ""')" "a live verify-suite: says why"
# A second stop is a continuation, which the gate approves at once, so the
# block must not ask the agent to wait and stop again: it says to run the
# suite itself, which waits on the lock and reuses what the run passed.
expect_in "lib/verify-suite.sh\" --root \"$REPO\" yourself" "$(printf '%s' "$out" | jq -r '.reason // ""')" "a live verify-suite: says to run the suite in this turn"
expect 1 "$(( $(date +%s) - start < 20 ))" "a live verify-suite: the stop does not wait out its budget"
expect 0 "$(verified)" "a live verify-suite: the checkout stays armed"
event implement "$NOW" state=start
out=$(stop)
expect approve "$(decision "$out")" "the same under the marker: a warning, not a block"
expect_in "verify-suite.sh is running" "$(printf '%s' "$out" | jq -r '.systemMessage // ""')" "the same under the marker: the warning says why"
expect 0 "$(runs)" "the same under the marker: no check runs"
expect 0 "$(verified)" "the same under the marker: the checkout stays armed"
event implement "$NOW" state=stop
kill "$holder" 2>/dev/null; wait "$holder" 2>/dev/null
suite
stop >/dev/null
expect 1 "$(runs)" "after the suite finished: the next stop reuses it"
fixture busy2 "$ONE"
wrote src/a.ts $((NOW - 100))
busy_lock
out=$(stop)
expect 0 "$(runs)" "a live suite started before the last write: no check runs"
expect block "$(decision "$out")" "a live suite started before the last write: the stop blocks"
expect 0 "$(verified)" "a live suite started before the last write: the checkout stays armed"
kill "$holder" 2>/dev/null; wait "$holder" 2>/dev/null

# --- the session's own suite in the background: the stop passes (#950) -------
# Claude Code starts a new turn when the task ends, so the stop leaves the
# checkout armed for the stop after it.
CMD="\"$SUITE\" --root x"
# task <command> [type] [status] -> a background_tasks array with that task
task() { jq -nc --arg c "$1" --arg t "${2:-shell}" --arg s "${3:-running}" '[{id: "b1", type: $t, status: $s, description: "d", command: $c}]'; }
# stop_bg <background_tasks json> [attended] [agent] -> the hook's JSON output
stop_bg() {
  jq -nc --arg s "$S" --arg c "$REPO" --arg a "${3:-}" --argjson b "$1" \
    '{session_id: $s, cwd: $c, stop_hook_active: false, background_tasks: $b}
     + (if $a == "" then {hook_event_name: "Stop"} else {hook_event_name: "SubagentStop", agent_id: $a, agent_type: "general-purpose"} end)' \
    | CLAUDE_CODE_SESSION_ATTENDED="${2-1}" bash "$HOOK" 2>/dev/null
}
fixture own '{"checks":[{"name":"count","command":"echo count >> \"$CNT\"; while [ ! -e \"$CNT.go\" ]; do sleep 0.1; done","required":true}]}'
wrote src/a.ts $((NOW - 100))
(cd "$REPO" && CLAUDE_CODE_SESSION_ID="$S" with_jq bash "$SUITE" >/dev/null 2>&1) & bg=$!
for _ in $(seq 600); do [ "$(runs)" = 1 ] && break; sleep 0.1; done
out=$(stop_bg "$(task "$CMD")")
expect approve "$(decision "$out")" "own background suite: the stop passes"
expect_in "Not verified yet" "$(printf '%s' "$out" | jq -r '.systemMessage // ""')" "own background suite: says nothing is verified yet"
expect 0 "$(verified)" "own background suite: the checkout stays armed"
expect 1 "$(runs)" "own background suite: the stop runs no check"
: > "$CNT.go"
wait "$bg"
out=$(stop_bg '[]')
expect approve "$(decision "$out")" "own background suite: the stop after it passes"
expect 1 "$(runs)" "own background suite: the stop after it reuses the run"
expect 1 "$(verified)" "own background suite: the stop after it records verified"

fixture ownfail '{"checks":[{"name":"count","command":"echo count >> \"$CNT\"; exit 1","required":true}]}'
wrote src/a.ts $((NOW - 100))
busy_lock; echo "$S" > "$lock/session"
expect approve "$(decision "$(stop_bg "$(task "$CMD")")")" "own background suite that will fail: the stop passes"
kill "$holder" 2>/dev/null; wait "$holder" 2>/dev/null
suite
expect block "$(decision "$(stop_bg '[]')")" "own background suite failed: the stop after it blocks"

# Everything that must still block.
fixture notown "$ONE"
wrote src/a.ts $((NOW - 100))
busy_lock
still_blocks() { expect block "$(decision "$1")" "$2: the stop still blocks"; }
still_blocks "$(stop_bg "$(task "$CMD")")" "a lock with no session"
: > "$lock/session"
still_blocks "$(stop_bg "$(task "$CMD")")" "a lock with an empty session"
echo other > "$lock/session"
still_blocks "$(stop_bg "$(task "$CMD")")" "another session's suite"
echo "$S" > "$lock/session"
still_blocks "$(stop)" "no background_tasks"
still_blocks "$(stop_bg '[]')" "an empty background_tasks"
still_blocks "$(stop_bg '"x verify-suite.sh"')" "background_tasks that is no array"
still_blocks "$(stop_bg "$(task 'npm run dev')")" "an unrelated background task"
still_blocks "$(stop_bg "$(task 'tail -F /tmp/verify-suite.sh.log')")" "a task on a file named after the suite"
still_blocks "$(stop_bg "$(task "$CMD >/tmp/l 2>&1 & npm run dev")")" "a suite detached inside another task"
still_blocks "$(stop_bg "$(task 'pnpm verify:suite-log')")" "a task whose script name only starts with verify:suite"
still_blocks "$(stop_bg "$(task 'pnpm verify:suite:fast')")" "a task running a variant of verify:suite"
still_blocks "$(stop_bg "$(task 'pnpm pre-verify:suite')")" "a task whose script name only ends with verify:suite"
still_blocks "$(stop_bg "$(task 'pnpm verify:suite >/tmp/l 2>&1 & npm run dev')")" "a wrapped suite detached inside another task"
still_blocks "$(stop_bg "$(task 'pnpm verify:suite')" 0)" "a wrapped suite in an unattended session"
# Payloads as Claude Code 2.1.358 sends them: a subagent's own tasks are
# listed beside it, its foreground commands are not.
AGENT_TASK='[{"id":"a1","type":"subagent","status":"running","description":"d","agent_type":"general-purpose"}]'
still_blocks "$(stop_bg "$AGENT_TASK")" "a suite in a running subagent's foreground"
still_blocks "$(stop_bg "$(task "$CMD" monitor)")" "a monitor task"
still_blocks "$(stop_bg "$(task "$CMD" shell completed)")" "a task that ended"
still_blocks "$(stop_bg "$(task "$CMD")" 0)" "an unattended session"
still_blocks "$(stop_bg "$(task "$CMD")" '')" "a session not known to be attended"
event write $((NOW - 90)) "root=$REPO" rel=src/a.ts kind=code agent=a1
still_blocks "$(stop_bg "$(task "$CMD")" 1 a1)" "a subagent's stop"
expect approve "$(decision "$(stop_bg "$(task "$CMD")")")" "the same lock with every condition met: the stop passes"
expect approve "$(decision "$(stop_bg "$(task "cd x && $CMD > /tmp/l 2>&1")")")" "a redirected suite after a cd: the stop passes"
expect approve "$(decision "$(stop_bg "$(jq -nc --argjson a "$AGENT_TASK" --argjson b "$(task "$CMD")" '$a + $b')")")" "a running subagent's background suite: the main session's stop passes"
out=$(stop_bg "$(task 'pnpm verify:suite 2>&1 | tail -22')")
expect approve "$(decision "$out")" "a project's verify:suite script (#972): the stop passes"
expect_in "Not verified yet" "$(printf '%s' "$out" | jq -r '.systemMessage // ""')" "a project's verify:suite script: says nothing is verified yet"
expect 0 "$(verified)" "a project's verify:suite script: the checkout stays armed"
event implement "$NOW" state=start
out=$(stop_bg "$(task "$CMD")")
expect approve "$(decision "$out")" "own background suite under the marker: the stop passes"
expect_in "Not verified yet" "$(printf '%s' "$out" | jq -r '.systemMessage // ""')" "own background suite under the marker: says nothing is verified yet"
expect 0 "$(verified)" "own background suite under the marker: the checkout stays armed"
event implement "$NOW" state=stop
expect 0 "$(runs)" "a live suite, blocked or passed: no stop runs a check"
kill "$holder" 2>/dev/null; wait "$holder" 2>/dev/null

# Two armed checkouts, the suite live in one: the other is verified, and the
# message does not call the whole stop passed.
fixture two "$ONE"
wrote src/a.ts $((NOW - 100))
WT="$REPO/.claude/worktrees/w1"
git -C "$REPO" worktree add -q -b w1 "$WT"
event write $((NOW - 90)) "root=$WT" rel=src/a.ts kind=code
lock="$REPO/.claude/state/locks/suite-$(printf '%s' "$WT" | cksum | cut -d' ' -f1)"
mkdir -p "$lock"; sleep 600 > /dev/null 2>&1 & holder=$!
echo "$holder" > "$lock/pid"; echo "$S" > "$lock/session"
out=$(stop_bg "$(task "$CMD")")
expect approve "$(decision "$out")" "own suite in one of two checkouts: the stop passes"
expect_in "Verification incomplete. Scope:" "$(printf '%s' "$out" | jq -r '.systemMessage // ""')" "own suite in one of two checkouts: not reported as passed"
expect 1 "$(runs)" "own suite in one of two checkouts: the other one's check runs"
expect "root=$REPO" "$(awk -F'\t' '$1 == "verified" { print $3 }' "$EVENTS")" "own suite in one of two checkouts: only the other is verified"
kill "$holder" 2>/dev/null; wait "$holder" 2>/dev/null
fi  # part 5

if part 2; then
# --- the provision block still applies under the marker (R8, R16) -----------
fixture prov "$ONE"
mkdir -p "$REPO/node_modules/dep"
printf '.claude/state/\nnode_modules\n.claude/worktrees/\n' > "$REPO/.gitignore"
printf '{"lockfileVersion":3}\n' > "$REPO/package-lock.json"
git -C "$REPO" add -A && git -C "$REPO" commit -q -m lock
PWT="$REPO/.claude/worktrees/p1"
git -C "$REPO" worktree add -q -b feature--p1 "$PWT"
with_jq bash "$CLAUDE_PLUGIN_ROOT/lib/worktree-provision.sh" "$PWT" --base feature >/dev/null 2>&1
printf '{"lockfileVersion":3,"x":1}\n' > "$PWT/package-lock.json"
event implement "$NOW" state=start
event write $((NOW - 100)) "root=$PWT" rel=src/a.ts kind=code agent=p1
out=$(jq -nc --arg s "$S" --arg c "$PWT" '{session_id: $s, cwd: $c, stop_hook_active: false, hook_event_name: "SubagentStop", agent_id: "p1", agent_type: "general-purpose"}' | bash "$HOOK" 2>/dev/null)
expect block "$(decision "$out")" "subagent stop under the marker: a stale provision record still blocks"
expect 0 "$(runs)" "subagent stop under the marker: still runs no check"
fi  # part 2


printf '%s passed, %s failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
