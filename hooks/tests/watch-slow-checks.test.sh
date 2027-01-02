#!/usr/bin/env bash
# Tests for hooks/watch-slow-checks.sh and the ledger in lib/health-watch.sh
# (docs/health-watch.md). Every time is a duration_ms in a payload, so no
# test waits. Runs without jq in no-jq.test.sh, and each hook call also under
# macOS's bash 3.2 (lib/tests/old-bash.sh).
#
# Usage: watch-slow-checks.test.sh [path-to-hook]

set -uo pipefail
# shellcheck source=lib/tests/parts.sh
. "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../lib/tests" && pwd)/parts.sh"
parts "1 2" "$@"

HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
PLUGIN=$(cd "$HERE/../.." && pwd)
HOOK="${1:-$PLUGIN/hooks/watch-slow-checks.sh}"
# shellcheck source=lib/tests/hide-jq.sh
. "$PLUGIN/lib/tests/hide-jq.sh"
# shellcheck source=lib/tests/old-bash.sh
. "$PLUGIN/lib/tests/old-bash.sh"
# shellcheck source=lib/tests/fewer-starts.sh
. "$PLUGIN/lib/tests/fewer-starts.sh"
export CLAUDE_PLUGIN_ROOT="$PLUGIN"
unset MYSPEC_DISABLE_HEALTH_WATCH CLAUDE_PROJECT_DIR

PASS=0
FAIL=0
ok()   { PASS=$((PASS + 1)); }
fail() { FAIL=$((FAIL + 1)); printf 'FAIL  %s\n' "$1" >&2; }
has()    { case "$NOTE" in *"$1"*) ok ;; *) fail "$2 (no '$1' in: $NOTE)" ;; esac; }
lacks()  { case "$NOTE" in *"$1"*) fail "$2 ('$1' in: $NOTE)" ;; *) ok ;; esac; }
silent() { if [ -z "$OUT" ]; then ok; else fail "$1 (got: $OUT)"; fi; }
eq()     { if [ "$1" = "$2" ]; then ok; else fail "$3 (want '$2', got '$1')"; fi; }

ROOT=$(cd "$(mktemp -d)" && pwd -P)
trap 'rm -rf "$ROOT"' EXIT
old_bash_dirs "$ROOT"
hide_jq_from_hooks
git_() { git -c user.email=t@t -c user.name=t "$@"; }
REPO="$ROOT/repo" WT="$ROOT/wt"
mkdir -p "$REPO/web/app"
git_ init -q -b main "$REPO"
printf '{"aiDir":".ai"}\n' > "$REPO/.myspec.json"
printf '.claude/state/\n' > "$REPO/.gitignore"
touch "$REPO/web/app/a"
git_ -C "$REPO" add -A
git_ -C "$REPO" commit -qm init
git_ -C "$REPO" worktree add -q -b feat/y "$WT"
LEDGER="$REPO/.claude/state/slow-checks.tsv"
reset() { rm -f "$LEDGER" "${LEDGER%.tsv}.old.tsv"; }

# run <session> <agent> <ms> <command> [cwd] [jq filter] -> OUT, NOTE
# REAL_BASH set: the hook starts as the harness starts it, and under BASH_DIR's
# bash. Unset: in a fork (fewer-starts.sh).
BASH_DIR="" REAL_BASH=1
run() {
  local payload sid cmd dir agent=""
  json_enc sid "$1"; json_enc cmd "$4"; json_enc dir "${5:-$REPO}"
  [ -z "$2" ] || agent=",\"agent_id\":\"$2\",\"agent_type\":\"general-purpose\""
  payload='{"session_id":'$sid',"cwd":'$dir',"hook_event_name":"PostToolUse","tool_name":"Bash","tool_input":{"command":'$cmd'},"tool_response":{"stdout":"\"duration_ms\": 999999"},"tool_use_id":"t","duration_ms":'$3$agent'}'
  [ -z "${6:-}" ] || payload=$(jq -c "$6" <<< "$payload")
  if [ -n "$REAL_BASH" ]; then
    OUT=$(cd "$REPO" && printf '%s' "$payload" | PATH="${BASH_DIR:+$BASH_DIR:}$PATH" bash "$HOOK" 2>&1)
  else
    OUT=$(cd "$REPO" && printf '%s' "$payload" | in_fork "$HOOK" 2>&1)
  fi
  NOTE=""
  [ -z "$OUT" ] || NOTE=$(printf '%s' "$OUT" | jq -r '.hookSpecificOutput.additionalContext // ""' 2>/dev/null)
}
rows() { awk -F '\t' -v t="$1" '$1 == t' "$LEDGER" 2>/dev/null | wc -l | tr -d ' '; }
key() { awk -F '\t' '$1 == "check" { k = $3 } END { print substr(k, 5) }' "$LEDGER" 2>/dev/null; }
# key_of <command> [cwd] -> the key a slow run of it is filed under, "" for none
key_of() { reset; run k "${3:-}" 130000 "$1" "${2:-$REPO}"; key; }
# secret <command> -> fails when hunter2 is in the ledger or in the note
secret() {
  reset; run k "" 130000 "$1"; run l "" 130000 "$1"
  [ -n "$NOTE" ] && ! grep -q hunter2 "$LEDGER" && case "$NOTE" in *hunter2*) false ;; esac && ok || fail "a secret shows, or no note came: $1 (got: $(key))"
}

if part 1; then
# --- the note, under every bash at hand -------------------------------------------
for BASH_DIR in "${TEST_BASH_DIRS[@]}"; do
  reset
  run s1 "" 900000 "make test"
  silent "the first slow run says nothing"
  eq "$(rows check)" 1 "the first slow run is recorded"
  run s2 a1 1040000 "cd $WT && CI=1 make test 2>&1 | tail -20" "$WT"
  eq "$(key)" "make test" "a run in a worktree, with env and a filter, has the same key"
  eq "$(printf '%s' "$OUT" | jq -r '.hookSpecificOutput.hookEventName')" PostToolUse "the event is named"
  has "the check \`make test\` took 17m 20s" "the note says how long"
  has "last 7 days: 1, by 1 agent(s) in 1 session(s)" "the note counts the earlier runs"
  has "Total waiting time with this run: 32m 20s" "the note sums the time"
  has "Deleting or skipping tests" "the note warns against skipping tests"
  lacks "Another agent" "nobody was told before"
  run s2 a1 1040000 "make test" "$WT"
  silent "the same agent is told once"
  run s2 a2 1040000 "make test" "$WT"
  has "Another agent got this note 0 minute(s) ago" "a second agent learns that another one was told"
  has "3, by 2 agent(s) in 2 session(s)" "agents and sessions are counted apart"
done
BASH_DIR="" REAL_BASH=""
grep -q $'\tbranch=feat/y\t' "$LEDGER" && grep -q $'\tbranch=main\t' "$LEDGER" && ok || fail "the ledger names the branch"
[ ! -e "$WT/.claude/state" ] && ok || fail "a worktree's runs go to the main checkout's ledger"

# --- slower than before -----------------------------------------------------------
reset
for ms in 40000 44000 42000; do run s1 "" "$ms" "make test"; silent "a run under the threshold says nothing"; done
run s1 "" 126000 "make test"
has "Its usual time was 42s (median of 3 earlier passing runs), so this run took 3.0 times as long" "a regression is told on its first slow run"
lacks "Earlier slow runs" "with no earlier slow run to count"

# --- no false alarm ---------------------------------------------------------------
reset
for c in "git log -p tests" "make build" "cat tests/a" "docker build -t app-test ." "pip install pytest" \
    "sleep 200; make test" "until make test; do sleep 5; done" "vendor/bin/phpunit --watch" \
    "tail -f test.log" "gh pr checks 1 --watch" "$PLUGIN/lib/verify-suite.sh --log /x/y"; do
  run s1 "" 400000 "$c"; run s2 "" 400000 "$c"
  silent "not a check: $c"
done
eq "$(rows check)" 0 "a command that is no check, or that waits, is not recorded"
run s1 "" 29999 "make test"; eq "$(rows check)" 0 "a run under 30 s is not recorded"
run s1 "" 400000 "make test" "$REPO" 'del(.duration_ms)'; eq "$(rows check)" 0 "no duration_ms, no row"
run s1 "" 400000 "make test" "$REPO" '.tool_input.run_in_background = true'; eq "$(rows check)" 0 "a background command is not recorded"
run s1 "" 400000 "make test" "$REPO" '.tool_response.backgroundTaskId = "b1"'; eq "$(rows check)" 0 "a command moved to the background at its limit is not recorded"
run s1 "" 400000 "make test" "$REPO" '.is_interrupt = true'; eq "$(rows check)" 0 "an interrupted command is not recorded"

# --- a failing run ----------------------------------------------------------------
FAILED='.hook_event_name = "PostToolUseFailure" | .error = "Exit code 2\nboom" | del(.tool_response)'
run s1 "" 400000 "make test" "$REPO" "$FAILED"
grep -q $'\texit=2\t' "$LEDGER" && ok || fail "a failing run is recorded with its exit code"
run s2 "" 400000 "make test" "$REPO" "$FAILED"
eq "$(printf '%s' "$OUT" | jq -r '.hookSpecificOutput.hookEventName')" PostToolUseFailure "a failing run gets the note under its own event"
fi  # part 1

if part 2; then
# --- keys -------------------------------------------------------------------------
eq "$(key_of "cd web/app && make lint" "$REPO" sub)" "(web/app) make lint" "the directory is part of the key"
eq "$(key_of "make lint" "$WT/web/app")" "(web/app) make lint" "also when it is the cwd, in a worktree"
eq "$(key_of "pytest $WT/web/app -k 'a b' > /x/out.txt")" "pytest web/app -k a b" "worktree prefixes and redirections go"
eq "$(key_of "timeout 600 bash -c 'cd web && make test'")" "(web) make test" "launchers and bash -c are looked through"
eq "$(key_of "make build && make lint && make test")" "make lint && make test" "only the checks of a list are named"
eq "$(key_of "API_TOKEN=abc make test DB_PASSWORD=abc --api-key abc --url=db://u:abc@h/x")" \
  "make test DB_PASSWORD=*** --api-key *** --url=db://***@h/x" "secrets are masked"
eq "$(key_of "docker compose exec -e SESSION=abc app make test")" "docker compose exec -e SESSION app make test" "a container env value goes"
eq "$(key_of "sleep 3; make test")" "make test" "a short sleep before a check is no wait"

# Secrets in every form an option takes them.
for c in "--env=DB_PASSWORD=hunter2" "--env=FOO=hunter2" "-eFOO=hunter2" "-e FOO=hunter2" "--header 'X-Api-Key: hunter2'" \
    "--header='X-Any: hunter2'" "'X-Any: hunter2'" "-H X-Any:hunter2" "X-Api-Key:hunter2" "--password hunter2" "--pass hunter2" \
    "-phunter2" "-u me:hunter2" "me:hunter2@host" "https://me:hunter2@host/x" "'a://x:hunter2@h b://y:hunter2@h'" \
    "https://me:hun/ter@hunter2@host" "'Authorization: Bearer hunter2'" "--opt=x=hunter2" "'run --password hunter2 x'" "--password='a hunter2'"; do
  secret "docker compose exec $c app make test"
done
secret "bash -c 'FOO=hunter2 make test --token hunter2'"
eq "$(key_of "jtest --passWithNoTests web/a.spec")" "jtest --passWithNoTests web/a.spec" "an option that only looks like a secret keeps its neighbour"

eq "$(key_of "make auth:test")" "make auth:***" "a masked word still names a check"

# The project's own test script is not the shell's test.
for c in script/test bin/test ./test; do eq "$(key_of "$c")" "$c" "$c is a check"; done
eq "$(key_of "test -f a")" "" "the builtin is none"

# Directories: a cd in a subshell ends with it, and the payload's cwd is where
# the main session's shell stands after the command.
mkdir -p "$REPO/api" "$REPO/web/web"
eq "$(key_of "(cd api && make test) && (cd web && make test)")" "(api) make test && (web) make test" "a cd in a subshell stays there"
eq "$(key_of "cd web && make test" "$REPO/web")" "(web) make test" "main session: a relative cd is not applied twice"
eq "$(key_of "cd .. && make test" "$REPO/web")" "(web) make test" "main session: cd .. ended in the cwd"
eq "$(key_of "make lint && cd web && make test" "$REPO/web")" "make lint && (web) make test" "main session: what ran before the cd ran above"
eq "$(key_of "cd web && make test" "$REPO/web" sub)" "(web/web) make test" "subagent: the cwd is where the command started"
eq "$(key_of "cd .. && make test" "$REPO/web" sub)" "make test" "subagent: cd .. leaves it"
reset; run k "" 130000 "cd .. && make test" "$REPO/web" '.tool_response.stderr = "Shell cwd was reset to /x"'
eq "$(key)" "make test" "a shell that was put back: the cwd is where the command started"
reset; run k "" 130000 "cd web && make test" "$REPO" '.hook_event_name = "PostToolUseFailure"'
eq "$(key)" "(web) make test" "a failed command: the cwd is where it started"

# A command line inside a container.
eq "$(key_of "docker compose exec app sh -c 'cd /app && pytest -q'")" "docker compose exec app sh -c (/app) pytest -q" "sh -c in a container is looked through"
eq "$(key_of "kubectl exec pod -- bash -lc 'make test'")" "kubectl exec pod -- bash -lc make test" "also with kubectl"
eq "$(key_of "docker exec app sh -c 'ls /srv'")" "" "and is no check by itself"
fi  # part 2

if part 1; then
# --- a pipe hides the result ------------------------------------------------------
result_of() { reset; run k "" 130000 "$1"; awk -F '\t' '{ print substr($5, 6) }' "$LEDGER"; }
for c in "make test 2>&1 | tail -20" "make test; echo done" "make test || true" "bash -c 'make test | tail'"; do eq "$(result_of "$c")" unknown "exit 0 says nothing: $c"; done
for c in "make test" "cd web; make test" "set -o pipefail; make test | tail" "make test && echo ok" "make test;"; do eq "$(result_of "$c")" 0 "exit 0 is a pass: $c"; done
# All rows unknown: early failures (31 s) do not pull the usual time down.
reset
for ms in 31000 90000 31000 94000 31000 92000; do run s1 "" "$ms" "make test | tail"; done
run s1 "" 130000 "make test | tail"
silent "130 s against 92 s is no clear change, whatever failed early"
run s2 "" 200000 "make test | tail"
has "Its usual time was 1m 33s (median of 4 earlier runs, some with an unknown result)" "the comparison works on piped runs"

# --- a submodule and a separate git dir -------------------------------------------
git_ init -q -b main "$ROOT/subsrc"; git_ -C "$ROOT/subsrc" commit -q --allow-empty -m i
git_ -C "$REPO" -c protocol.file.allow=always submodule --quiet add "$ROOT/subsrc" libs/sub
mkdir -p "$REPO/libs/sub/a"
eq "$(key_of "make test" "$REPO/libs/sub")" "(libs/sub) make test" "a submodule's check is not its superproject's"
eq "$(key_of "make test" "$REPO/libs/sub/a")" "(libs/sub/a) make test" "nor is one in a directory of it"
git_ init -q -b main --separate-git-dir "$ROOT/sep.git" "$ROOT/sep"; mkdir -p "$ROOT/sep/x/app" "$ROOT/sep/y/app"
printf '{"aiDir":".ai"}\n' > "$ROOT/sep/.myspec.json"
SEP="$ROOT/sep.git/myspec-state/slow-checks.tsv"
run s1 "" 400000 "make test" "$ROOT/sep/x/app"; run s1 "" 400000 "make test" "$ROOT/sep/y/app"
eq "$(cut -f3 "$SEP" | tr '\n' ' ')" "key=(x/app) make test key=(y/app) make test " "a separate git dir: two directories are two keys"

# --- the project's own checks -----------------------------------------------------
mkdir -p "$REPO/.claude"
printf '{"checks":[{"name":"Q","command":"./quality.sh && ./more.sh","cwd":"web","required":true}]}\n' > "$REPO/.claude/verification.json"
eq "$(key_of "cd web && ./quality.sh && ./more.sh | tail -5")" "(web) ./quality.sh && (web) ./more.sh" "a check in verification.json counts, whatever its name"
eq "$(key_of "./quality.sh")" "" "a part of it does not"
rm "$REPO/.claude/verification.json"

# --- settings ---------------------------------------------------------------------
reset
printf '{"aiDir":".ai","feedback":{"slowCheckSeconds":600}}\n' > "$REPO/.myspec.json"
run s1 "" 400000 "make test"; run s2 "" 400000 "make test"
silent "a raised threshold holds"
run s1 "" 700000 "make test"; run s2 "" 700000 "make test"
has "(10m 0s or longer)" "the note names the threshold"
reset
printf '{"aiDir":".ai","feedback":{"healthWatch":false}}\n' > "$REPO/.myspec.json"
run s1 "" 400000 "make test"; [ ! -e "$LEDGER" ] && ok || fail "healthWatch false records nothing"
printf '{"aiDir":".ai"}\n' > "$REPO/.myspec.json"
export MYSPEC_DISABLE_HEALTH_WATCH=1
run s1 "" 400000 "make test"; [ ! -e "$LEDGER" ] && ok || fail "MYSPEC_DISABLE_HEALTH_WATCH=1 records nothing"
unset MYSPEC_DISABLE_HEALTH_WATCH
mkdir -p "$ROOT/other"; git_ init -q "$ROOT/other"
run s1 "" 400000 "make test" "$ROOT/other"
[ ! -e "$ROOT/other/.claude" ] && ok || fail "a repository without myspec gets no state"

# --- the ledger: concurrent writers, a size limit, an old or cut line ---------------
reset
for i in 1 2 3 4 5 6 7 8; do run "c$i" "" 400000 "make test" & done
wait
eq "$(awk -F '\t' '$1 == "check" && $NF == "."' "$LEDGER" | wc -l | tr -d ' ')" 8 "eight writers at once leave eight whole rows"
NOW=$(date +%s)
printf 'check\t%s\tkey=make test\tms=500000\texit=0\tvia=hook\tsession=old\tagent=\tbranch=x\t.\n' $((NOW - 700000)) > "$LEDGER"
printf 'check\t%s\tkey=make test\tms=500' "$NOW" >> "$LEDGER"
run s1 "" 400000 "make test"
silent "a run older than 7 days and a cut line do not count"
eq "$(tail -1 "$LEDGER" | cut -f1)" check "a row after a cut line starts on its own line"
awk -v n="$NOW" 'BEGIN { for (i = 0; i < 3000; i++) printf "check\t%d\tkey=make lint\tms=130000\texit=0\tvia=hook\tsession=s%d\tagent=\tbranch=some/long/branch/name\t.\n", n, i }' > "$LEDGER"
run s1 "" 400000 "make lint"
[ -s "${LEDGER%.tsv}.old.tsv" ] && [ "$(wc -l < "$LEDGER")" -le 2 ] && ok || fail "a full ledger is rotated"
has "last 7 days: 3000" "the rotated rows still count"
fi  # part 1


printf '\n%d passed, %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
