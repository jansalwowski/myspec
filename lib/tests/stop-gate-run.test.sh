#!/usr/bin/env bash
# Function tests for lib/stop-gate/run.sh: the caps, the container-exec
# forms, `cwd`, `paths` and `runIn` verdicts, loading checks through the
# settings reader, and the capped runner with its cleanup
# (docs/stop-gate.md, R5, R7, R8a, R11, R12; docs/verify-check-escapes.md).
# The module is sourced and its functions called on small fixtures; the
# end-to-end paths stay in hooks/tests/verify-before-stop*.test.sh.
#
# Usage: stop-gate-run.test.sh [path-to-lib]

set -uo pipefail
# shellcheck source=lib/tests/parts.sh
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/parts.sh"
parts "1 2 3" "$@"

LIB="${1:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
command -v jq >/dev/null 2>&1 || { echo "FATAL: jq is required" >&2; exit 1; }
# shellcheck source=lib/hook-core.sh
. "$LIB/hook-core.sh"
# shellcheck source=lib/session-event.sh
. "$LIB/session-event.sh"
# shellcheck source=lib/stop-gate/arm.sh
. "$LIB/stop-gate/arm.sh"
# shellcheck source=lib/stop-gate/run.sh
. "$LIB/stop-gate/run.sh"

ROOT=$(cd "$(mktemp -d)" && pwd -P)
RAN="$ROOT/ran"
PIDS="$ROOT/pids"
mkdir -p "$PIDS"
trap 'for p in "$PIDS"/*; do [ -f "$p" ] && kill "$(cat "$p")" 2>/dev/null; done; rm -rf "$ROOT"' EXIT

PASS=0
FAIL=0
ok()   { PASS=$((PASS + 1)); }
fail() { FAIL=$((FAIL + 1)); printf 'FAIL  %s\n' "$1" >&2; }
eq() { if [ "$1" = "$2" ]; then ok; else fail "$3 (want '$2', got '$1')"; fi; }
has() { case "$1" in *"$2"*) ok ;; *) fail "$3 (no '$2' in: $1)" ;; esac; }
lacks() { case "$1" in *"$2"*) fail "$3 ('$2' in: $1)" ;; *) ok ;; esac; }
alive() { [ -f "$PIDS/$1" ] && kill -0 "$(cat "$PIDS/$1")" 2>/dev/null; }

git_() { git -c user.email=t@t -c user.name=t "$@"; }
REPO="$ROOT/app"
mkdir -p "$REPO/.claude" "$REPO/api" "$REPO/web"
git_ init -q -b main "$REPO"
printf '.claude/worktrees/\n.claude/state/\n' > "$REPO/.gitignore"
printf '<?php\n' > "$REPO/api/a.php"
printf 'export {}\n' > "$REPO/web/a.ts"
printf '{"checks":[]}\n' > "$REPO/.claude/verification.json"
git_ -C "$REPO" add -A
git_ -C "$REPO" commit -q -m init
NESTED="$REPO/.claude/worktrees/nested"
git_ -C "$REPO" worktree add -q -b feat-nested "$NESTED" main
OUTSIDE="$ROOT/outside-wt"
git_ -C "$REPO" worktree add -q -b feat-outside "$OUTSIDE" main

N=0
# gate <root> <checks json> [kind:rel...] -> a JSON summary of one run_checks
# over <root>, each argument a write event of a new session. Env reaches it;
# GATE_HOME names the checkout holding the state file (default: REPO).
gate() {
  local root="$1" cfg="$2" a
  shift 2
  N=$((N + 1))
  SESSION_ID="run-$N"
  rm -rf "$RAN" && mkdir -p "$RAN"
  for a in "$@"; do
    session_append "${GATE_HOME:-$REPO}" "$SESSION_ID" "$(jq -nc --arg r "$root" --arg k "${a%%:*}" --arg p "${a#*:}" '{t: "write", root: $r, rel: $p, kind: $k}')"
  done
  printf '%s\n' "$cfg" > "$root/.claude/verification.json"
  (
    arm_init "${GATE_HOME:-$REPO}"
    arm_root "$root"
    run_init
    trap run_cleanup_files EXIT
    run_checks "$root/.claude/verification.json"
    jq -n --arg ran "$CHECKS_RAN" \
      --argjson failed "$(jq -nc '$ARGS.positional' --args ${FAILED_CHECKS[@]+"${FAILED_CHECKS[@]}"})" \
      --argjson timed "$(jq -nc '$ARGS.positional' --args ${TIMED_OUT_CHECKS[@]+"${TIMED_OUT_CHECKS[@]}"})" \
      --argjson unver "$(jq -nc '$ARGS.positional' --args ${UNVERIFIABLE_CHECKS[@]+"${UNVERIFIABLE_CHECKS[@]}"})" \
      --argjson output "$(jq -nc '$ARGS.positional' --args ${FAILED_OUTPUT[@]+"${FAILED_OUTPUT[@]}"})" \
      --argjson scope "$(jq -nc '$ARGS.positional' --args ${SCOPE_NOTES[@]+"${SCOPE_NOTES[@]}"})" \
      --argjson notrun "$(jq -nc '$ARGS.positional' --args ${NOT_RUN_CHECKS[@]+"${NOT_RUN_CHECKS[@]}"})" \
      '{ran: ($ran | tonumber), failed: $failed, timed: $timed, unver: $unver, notrun: $notrun, output: ($output | join("\n---\n")), scope: ($scope | join(" "))}'
  )
}
check() {  # check <name> <command> [extra json] -> a required check that records its run
  local x="${3:-}"
  [ -n "$x" ] || x='{}'
  jq -nc --arg n "$1" --arg c "echo ran > $RAN/$1; $2" --argjson x "$x" '{name: $n, command: $c, required: true} + $x'
}
ran() { [ -f "$RAN/$1" ] && printf yes || printf no; }
f() { printf '%s' "$1" | jq -r "$2"; }

parsed() { CHECKS_JSON="[$1]"; parse_checks; }  # parsed <check json> -> its fields, as check 0

REPO_ROOT="$REPO"
MYSPEC_BASE_REF=""

if part 1; then
# --- caps (R7) --------------------------------------------------------------------
caps() { (MYSPEC_CHECK_CAP_SECONDS="$1" run_init; printf '%s/%s' "$CHECK_CAP_SECONDS" "$CLEANUP_CAP_SECONDS"; rm -f "$CAP_SENTINEL"); }
eq "$(caps '')" 120/30 "the default caps"
eq "$(caps 5)" 5/5 "a lower check cap lowers the cleanup cap with it"
eq "$(caps 60)" 60/30 "the cleanup cap is never above 30 s"
eq "$(caps 500)" 120/30 "the variable cannot raise the cap"
eq "$(caps abc)" 120/30 "a non-number is ignored"
eq "$(caps 0)" 120/30 "zero is ignored"

# --- the gate budget (R13) ---------------------------------------------------------------
budget() { (unset GATE_DEADLINE; MYSPEC_GATE_BUDGET_SECONDS="$1" gate_budget_init; printf '%s' "$GATE_BUDGET_SECONDS"); }
eq "$(budget '')" 300 "the default budget"
eq "$(budget 40)" 40 "a lower budget is honoured"
eq "$(budget 301)" 300 "the variable cannot raise the budget"
eq "$(budget 100000)" 300 "nor raise it by much"
eq "$(budget -5)" 300 "a negative value is ignored"
eq "$(budget 0)" 300 "zero is ignored"
# A fixed clock: two real `date` calls straddle a second boundary now and then.
eq "$( (date() { echo 1000; }; GATE_DEADLINE=990; gate_remaining) )" 0 "a spent budget has 0 s left"
eq "$( (date() { echo 1000; }; GATE_DEADLINE=1060; gate_remaining) )" 60 "the seconds left"

# --- container_exec_form (R8a) ----------------------------------------------------------
for c in "docker exec app make lint" \
         "docker container exec app make lint" \
         "docker compose exec svc make lint" \
         "docker-compose -f compose.yaml exec svc make lint" \
         "podman exec app make lint" \
         "podman container exec app make lint" \
         "podman compose exec svc make lint" \
         "podman-compose exec svc make lint" \
         "docker  compose   exec svc make lint" \
         "docker --context ci compose -p app exec svc make lint" \
         "docker compose exec -w /srv/wt svc make lint" \
         "true && docker compose exec -T svc make lint" \
         "sh -c 'docker exec app make lint'" \
         "env /usr/local/bin/docker exec app make lint"; do
  container_exec_form "$c" && ok || fail "exec form: '$c' is a container exec"
done
for c in "docker run --rm -v .:/srv img make lint" \
         "docker container ls" \
         "docker compose ps" \
         "docker compose run --rm svc make lint" \
         "docker compose run svc sh -c exec" \
         "echo mydocker exec"; do
  container_exec_form "$c" && fail "exec form: '$c' is not a container exec" || ok
done

# --- check_cwd ----------------------------------------------------------------------------
cwd_of() { parsed "$1"; check_cwd 0; printf '%s|%s' "$CHECK_CWD" "$CWD_IGNORED"; }
eq "$(cwd_of '{}')" "|" "no cwd: the root"
eq "$(cwd_of '{"cwd":"api"}')" "api|" "a relative cwd"
eq "$(cwd_of '{"cwd":"./web/"}')" "web|" "./ and a trailing / are dropped"
eq "$(cwd_of '{"cwd":"."}')" "|" ". is the root"
eq "$(cwd_of '{"cwd":""}')" "|" "an empty cwd is the root, as doctor reads it (#255 review)"
eq "$(cwd_of '{"cwd":"./api/"}')" "api|" "./api/ is api"
for bad in '"/tmp"' '"../app"' '"api/../.."' '"api/../x"' '".//api"' '"./.."' '3'; do
  eq "$(cwd_of "{\"cwd\":$bad}")" "|$bad" "cwd $bad is ignored and named"
done

# MYSPEC_SESSION_FILES as a check with a cwd sees it (#255 review).
eq "$(relative_to api api/a.php)" "a.php" "under the cwd the prefix goes"
eq "$(relative_to api web/a.ts)" "../web/a.ts" "outside the cwd the path gets ../"
eq "$(relative_to api/sub api/a.php)" "../a.php" "a shared parent costs no ../"
eq "$(relative_to api/sub web/a.ts)" "../../web/a.ts" "one ../ per unshared segment"
eq "$(relative_to api apiary/x.ts)" "../apiary/x.ts" "a name that only starts like the cwd is outside it"
eq "$(relative_to "" web/a.ts)" "web/a.ts" "no cwd: repo-relative"
eq "$(MYSPEC_SESSION_FILES=$'api/a.php\nweb/a.ts' session_files_from api)" "$(printf 'a.php\n../web/a.ts')" "session_files_from maps each file"
eq "$(MYSPEC_SESSION_FILES=$'api/a.php\nweb/a.ts' session_files_from "")" "$(printf 'api/a.php\nweb/a.ts')" "session_files_from without a cwd keeps the list"

# --- paths_verdict (R11) ----------------------------------------------------------------------
# verdict <glob json list> <session file> -> PATHS_VERDICT, with git's view empty.
verdict() {
  MYSPEC_SESSION_FILES="$2" UNSEEN_READY=1 UNSEEN_FILES=""
  parsed "{\"paths\":$1}"; paths_verdict 0
  printf '%s' "$PATHS_VERDICT"
}
glob_case() {  # glob_case <glob> <path> <run|skip> <desc>
  eq "$(verdict "$(jq -nc --arg g "$1" '[$g]')" "$2")" "$3" "glob '$1' vs '$2': $4"
}
glob_case 'api/**' api/a.php run "** under a directory"
glob_case 'api/**' api/v1/deep/a.php run "** spans segments"
glob_case 'api/**' apix/a.php skip "a directory prefix is a whole segment"
glob_case 'api/' api/v1/a.php run "a trailing / is everything under it"
glob_case '**/*.php' a.php run "**/ matches zero segments"
glob_case '**/*.php' api/v1/a.php run "**/ matches several segments"
glob_case '*.php' api/a.php skip "* stays within one segment and the glob is anchored at the root"
glob_case '*.php' a.php run "* at the root"
glob_case 'api/*/a.php' api/v1/a.php run "* is one segment"
glob_case 'api/*/a.php' api/v1/v2/a.php skip "* is not two segments"
glob_case 'a/**/b.ts' a/b.ts run "a/**/b matches a/b"
glob_case 'a/**/b.ts' a/x/y/b.ts run "a/**/b matches deeper"
glob_case 'src/?.go' src/a.go run "? is one character"
glob_case 'src/?.go' src/ab.go skip "? is not two characters"
glob_case './web/**' web/a.ts run "a leading ./ is dropped"
glob_case 'web/a.ts' web/axts skip ". is literal"
glob_case 'web/[ab].ts' web/a.ts skip "[ is literal, not a class"
glob_case 'web/[ab].ts' 'web/[ab].ts' run "[ matches itself"
glob_case 'a**b/x' azzb/x run "** inside a segment is a plain *"
glob_case 'a**b/x' a/b/x skip "** inside a segment does not cross /"
eq "$(verdict '["api/**","web/**"]' "$(printf 'docs/x.md\nweb/tsconfig.json')")" run "any glob, any written file (a non-code one included)"
for bad in '"api/**"' '[]' '["/abs/**"]' '["../api/**"]' '[""]' '[1]'; do
  eq "$(verdict "$bad" web/a.ts)" ignored "paths $bad is unusable"
done
MYSPEC_SESSION_FILES="" UNSEEN_READY=1 UNSEEN_FILES=""
parsed '{"name":"x"}'; paths_verdict 0
eq "$PATHS_VERDICT" run "no paths: the check runs"

# Changes the ledger cannot see run the check: git's view of the checkout.
unseen_verdict() {  # unseen_verdict <root> -> the verdict of api/** with only web/a.ts written
  REPO_ROOT="$1"
  base_ref
  MYSPEC_SESSION_FILES=web/a.ts UNSEEN_READY=0
  parsed '{"paths":["api/**"]}'; paths_verdict 0
  printf '%s' "$PATHS_VERDICT"
}
U="$REPO/.claude/worktrees/unseen"
git_ -C "$REPO" worktree add -q -b feat-unseen "$U" main
eq "$(unseen_verdict "$U")" skip "unseen: a clean api/ skips"
rm "$U/api/a.php"
eq "$(unseen_verdict "$U")" run "unseen: an rm the ledger lacks runs the check"
git_ -C "$U" checkout -q -- api/a.php
printf '<?php // gen\n' > "$U/api/gen.php"
eq "$(unseen_verdict "$U")" run "unseen: an untracked file (codegen) runs the check"
rm "$U/api/gen.php"
printf '<?php // v2\n' > "$U/api/a.php"
git_ -C "$U" commit -q -am "api change"
eq "$(unseen_verdict "$U")" run "unseen: a commit against the base (git revert) runs the check"
# A git that fails says nothing, which is not "nothing changed": with a
# corrupt index git status and git diff exit 128 with empty output.
git_ -C "$U" checkout -q -B feat-unseen main
eq "$(unseen_verdict "$U")" skip "unseen: fixture: back on the base, a clean api/ skips"
U_INDEX=$(git -C "$U" rev-parse --path-format=absolute --git-path index)
cp "$U_INDEX" "$ROOT/index.keep"
printf 'not an index\n' > "$U_INDEX"
git -C "$U" status --porcelain >/dev/null 2>&1 && fail "unseen: fixture: git status fails on the corrupt index" || ok
eq "$(unseen_verdict "$U")" unknown "unseen: a git status that fails runs the check, as unknown"
eq "$(REPO_ROOT="$U" CHECKOUT_FILES_ROOT=""; parsed '{"knownFailures":[{"path":"api/legacy/**","reason":"red on main"}]}'; known_failures_verdict 0; printf '%s|%s' "$KNOWN_STATE" "$KNOWN_WHY")" \
  "ignored|git ls-files failed in this checkout, so its entries could not be measured against the checkout's files" \
  "knownFailures: a file list git cannot give ignores the setting"
cp "$ROOT/index.keep" "$U_INDEX"
eq "$(unseen_verdict "$U")" skip "unseen: the index restored, a clean api/ skips again"
NOGIT_DIR="$ROOT/nogit"
mkdir -p "$NOGIT_DIR"
eq "$(GIT_CEILING_DIRECTORIES="$ROOT"; export GIT_CEILING_DIRECTORIES; unseen_verdict "$NOGIT_DIR")" skip "unseen: outside a work tree there is no view to ask for"

# --- check_workdir and main_checkout (R12) -------------------------------------------------------
CONTAINERS_JSON='{"app":{"mountSource":".","mountTarget":"/var/www/html"},"apionly":{"mountSource":"./api/","mountTarget":"/srv/api/"}}'
CONTAINERS_NOTES=""
workdir() {  # workdir <root> <container> [cwd] -> the workdir, or "refused: <reason>"
  if check_workdir "$1" "$2" "${3:-}"; then printf '%s' "$CHECK_WORKDIR"; else printf 'refused: %s' "$REFUSE_REASON"; fi
}
eq "$(workdir "$REPO" app)" /var/www/html "main checkout: mountTarget"
eq "$(workdir "$REPO" apionly)" /srv/api "main checkout: a subdirectory mount is its own mountTarget"
eq "$(workdir "$NESTED" app)" /var/www/html/.claude/worktrees/nested "nested worktree: its path under the mount"
has "$(workdir "$NESTED" apionly)" "this worktree is not visible inside the container" "nested worktree outside an api/ mount is refused"
has "$(workdir "$OUTSIDE" app)" "this worktree is not visible inside the container" "a worktree outside mountSource is refused"
# shellcheck disable=SC2016 # backticks in the expected message
has "$(workdir "$REPO" nope)" 'runIn names container "nope", which `containers`' "an undefined container is refused"
eq "$(workdir "$NESTED" app api)" /var/www/html/.claude/worktrees/nested/api "cwd: the workdir includes it"
eq "$(workdir "$REPO" apionly api/sub)" /srv/api/sub "cwd: relative to a subdirectory mount"
has "$(workdir "$REPO" apionly web)" 'cwd "web" is not under mountSource' "cwd outside mountSource is refused"
CONTAINERS_JSON=null
# shellcheck disable=SC2016 # backticks in the expected message
has "$(workdir "$REPO" app)" 'which `containers` in .claude/verification.json does not define' "no containers setting: refused as undefined"
for spec in '{"mountSource":".//api","mountTarget":"/srv"}' '{"mountSource":"","mountTarget":"/srv"}' '{"mountSource":"."}' '{"mountSource":".","mountTarget":"srv"}' '{"mountSource":"../x","mountTarget":"/srv"}' '{"mountTarget":"/srv"}' '"x"'; do
  CONTAINERS_JSON="{\"app\":$spec}"
  has "$(workdir "$REPO" app)" "refused: container \"app\" needs mount" "container $spec is refused"
done
fi  # part 1

if part 2; then
# --- run_checks: the per-check order and its messages --------------------------------------------

# jq starts per stop (#760): reading the checks costs the same for 5 checks as
# for 1, with paths, cwd and knownFailures set. A jq first on PATH logs each
# call made while run_checks runs.
JQ_WRAP="$ROOT/jq-wrap"
mkdir -p "$JQ_WRAP"
printf '#!/bin/sh\necho x >> "%s"\nexec "%s" "$@"\n' "$ROOT/jq-calls" "$(command -v jq)" > "$JQ_WRAP/jq"
chmod +x "$JQ_WRAP/jq"
jq_calls() {  # jq_calls <checks json> -> how many jq processes run_checks started
  printf '{"checks":%s}\n' "$1" > "$REPO/.claude/verification.json"
  : > "$ROOT/jq-calls"
  (
    SESSION_ID=jq-count
    arm_init "$REPO"
    arm_root "$REPO"
    run_init
    trap run_cleanup_files EXIT
    # shellcheck disable=SC2030 # local to this subshell on purpose
    PATH="$JQ_WRAP:$PATH"
    run_checks "$REPO/.claude/verification.json" >/dev/null 2>&1
  )
  LC_ALL=C awk 'END { print NR }' "$ROOT/jq-calls"
}
scoped() { check "$1" true '{"paths":["api/**","web/**"],"cwd":"api","knownFailures":[{"path":"api/a.php","reason":"r"}]}'; }
one=$(jq_calls "[$(scoped J1)]")
five=$(jq_calls "[$(scoped J1),$(scoped J2),$(scoped J3),$(scoped J4),$(scoped J5)]")
eq "$five" "$one" "jq: 5 checks start as many jq processes as 1 (got $one for 1)"

# parse_checks reads each field as `$(jq -r ...)` did: "true" as a string is
# required, a non-string as JSON, trailing newlines dropped, a false runIn
# as none, and an entry that is not an object is never required.
CHECKS_JSON='["x",{"name":7,"command":"a\nb\n\n","required":"true","runIn":false,"cwd":"api\n"},{"name":"n","required":1}]'
parse_checks
eq "$C_COUNT|${C_REQ[0]:-}|${C_REQ[1]}|${C_REQ[2]}" "3||1|" "parse_checks: which entries are required"
eq "${C_NAME[1]}|${C_CMD[1]}|${C_RUNIN[1]}|${C_CWD[1]}" "7|a"$'\n'"b||sapi" "parse_checks: JSON for a non-string, trailing newlines dropped, a false runIn is none"
# order_checks: the checks a verify stamp still stands for come last, after
# `reuse`; a list or containers map that changed since stamp_covers read it,
# or another count of required checks, reuses none (R17).
order() {  # order <reused> <stamp's checks> <stamp's containers> <stamp's count>
  (
    # shellcheck disable=SC2034 # order_checks reads them
    ROOT_LABEL="" CONTAINERS_JSON='{}' STAMP_REUSED="$1" STAMP_CHECKS_JSON="$2" STAMP_CONTAINERS_JSON="$3" STAMP_CHECK_COUNT="$4"
    order_checks
    printf '%s|%s' "${CHECK_ORDER[*]}" "$REUSED_NAMES"
  )
}
CHECKS_JSON='[{"name":"a","required":true},{"name":"opt"},{"name":"b","required":true},{"name":"c","required":true}]'
parse_checks
eq "$(order ' 0 2 ' "$CHECKS_JSON" '{}' 3)" "2 reuse 0 3|a, c" "order_checks: the reused checks come last"
eq "$(order '' "$CHECKS_JSON" '{}' 3)" "0 2 3|" "order_checks: no reuse, the checks as listed"
eq "$(order ' 0 2 ' '[]' '{}' 3)" "0 2 3|" "order_checks: another list of checks reuses none"
eq "$(order ' 0 2 ' "$CHECKS_JSON" '{"app":{}}' 3)" "0 2 3|" "order_checks: another containers map reuses none"
eq "$(order ' 0 2 ' "$CHECKS_JSON" '{}' 2)" "0 2 3|" "order_checks: another count of required checks reuses none"
CHECKS_JSON='{"not":"a list"}'
parse_checks
eq "$C_COUNT" 0 "parse_checks: checks that are not a list are none"

out=$(gate "$REPO" "{\"checks\":[$(check Api true '{"paths":["api/**"]}'),$(check Web true '{"paths":["web/**"]}'),{\"name\":\"Opt\",\"command\":\"true\",\"required\":false,\"paths\":[\"web/**\"]}]}" code:api/a.php)
eq "$(ran Api)$(ran Web)" yesno "paths: the matching check runs, the other is skipped"
has "$(f "$out" .scope)" "Web: skipped, no file this session wrote matches its paths (web/**)" "paths: the skip is named with its globs"
lacks "$(f "$out" .scope)" "Opt" "a check that is not required is neither run nor reported"
out=$(gate "$REPO" "{\"checks\":[$(check B true '{"paths":[1]}')]}" code:web/a.ts)
eq "$(ran B)" yes "paths unusable: the check runs"
has "$(f "$out" .scope)" "B: its paths setting was ignored" "paths unusable: the message names it"
# A check that runs only because git could not list the changes says so.
cp "$REPO/.git/index" "$ROOT/repo-index.keep"
printf 'not an index\n' > "$REPO/.git/index"
out=$(gate "$REPO" "{\"checks\":[$(check G 'exit 1' '{"paths":["nowhere/**"]}')]}" code:api/a.php)
cp "$ROOT/repo-index.keep" "$REPO/.git/index"
eq "$(ran G)" yes "paths, git failed: the check runs"
has "$(f "$out" .scope)" "G: no file this session wrote matches its paths (nowhere/**), but git status or git diff failed in this checkout" "paths, git failed: the message names the failed git"

out=$(gate "$NESTED" "{\"checks\":[$(check C 'pwd -P > '"$RAN"'/C.pwd' '{"cwd":"api"}'),$(check D 'pwd -P > '"$RAN"'/D.pwd' '{"cwd":"/tmp"}')]}" code:api/a.php)
eq "$(cat "$RAN/C.pwd")" "$NESTED/api" "cwd: under the verified checkout, not the main one"
eq "$(cat "$RAN/D.pwd")" "$NESTED" "cwd unusable: the check runs from the root"
has "$(f "$out" .scope)" ": its cwd setting was ignored, so the check ran from the checkout root" "cwd unusable: the message names it"
out=$(gate "$NESTED" "{\"checks\":[$(check M true '{"cwd":"missing"}')]}" code:api/a.php)
eq "$(ran M)$(f "$out" '.failed | length')" no0 "cwd missing: the check does not run and is not a failure (#255 review)"
eq "$(f "$out" '.unver | join(",")')" "M [in $NESTED]" "cwd missing: the check is unverifiable"
has "$(f "$out" .output)" "[M [in $NESTED] not run: cwd missing] missing is not a directory in $NESTED" "cwd missing: the message names the directory"
has "$(f "$out" .output)" "This is not a test failure." "cwd missing: and says it is not a failure"

# knownFailures (R15, #394): validated like paths, stale once the check passes.
kv() {  # kv <knownFailures json> -> KNOWN_STATE|KNOWN_GLOBS
  parsed "{\"knownFailures\":$1}"; known_failures_verdict 0
  printf '%s|%s' "$KNOWN_STATE" "$KNOWN_GLOBS"
}
eq "$(parsed '{"name":"x"}'; known_failures_verdict 0; printf '%s' "$KNOWN_STATE")" absent "knownFailures: absent"
eq "$(kv '[{"path":"tests/legacy/**","reason":"red on main"},{"path":"b_test.go","reason":"flaky"}]')" "list|tests/legacy/**, b_test.go" "knownFailures: a list of {path, reason}"
eq "$(parsed '{"knownFailures":[{"path":"a/**","reason":"r\tq\nz"}]}'; known_failures_verdict 0; printf '%s' "$KNOWN_ENTRIES")" "$(glob_regex 'a/**')"$'\t'"a/**"$'\t'"r q z" "knownFailures: entries are regex, glob and reason, a tab or newline in it a space"
for bad in '"tests/**"' '[]' '["tests/**"]' '[{"path":"a/**"}]' '[{"path":"a/**","reason":""}]' '[{"path":"a/**","reason":"  "}]' '[{"path":"/abs/**","reason":"r"}]' '[{"path":"../x","reason":"r"}]' '[{"path":"a/**","reason":"r"},{"path":"","reason":"r"}]' '[{"path":1,"reason":"r"}]'; do
  eq "$(kv "$bad")" "ignored|" "knownFailures $bad is ignored"
done
out=$(gate "$REPO" "{\"checks\":[$(check K 'exit 1' '{"knownFailures":[{"path":"a/**"}]}')]}" code:a.ts)
has "$(f "$out" .scope)" 'K: its knownFailures setting was ignored, so a failure blocks as usual' "knownFailures unusable: the message names it"
has "$(f "$out" .scope)" '(got [{"path":"a/**"}])' "knownFailures unusable: and shows the value"
out=$(gate "$REPO" "{\"checks\":[$(check K true '{"knownFailures":[{"path":"a/**","reason":"r"}]}')]}" code:a.ts)
has "$(f "$out" .scope)" "K: passed this run with knownFailures set (a/**). If those files ran, they did not fail here: check whether they still fail on the default branch before removing the entries" "knownFailures on a pass: the entries may be stale, checked on the default branch first (PR #400 review)"
lacks "$(f "$out" .scope)" "no longer fail" "knownFailures on a pass: a flaky entry is not called fixed"
# A timeout whose cleanup succeeds is not a pass (PR #400 review).
out=$(MYSPEC_CHECK_CAP_SECONDS=1 gate "$REPO" "{\"checks\":[$(check K 'sleep 5' '{"cleanup":"true","knownFailures":[{"path":"a/**","reason":"r"}]}')]}" code:a.ts)
eq "$(f "$out" '.timed | length')" 1 "knownFailures on a timeout: the check timed out"
lacks "$(f "$out" .scope)" "K: passed" "knownFailures on a timeout with a cleanup: not called passed"
# A catch-all entry would list every failure as known (PR #400 review).
for wide in '**' '**/*'; do
  out=$(gate "$REPO" "{\"checks\":[$(check K 'exit 1' "$(jq -nc --arg g "$wide" '{knownFailures: [{path: $g, reason: "r"}]}')")]}" code:a.ts)
  has "$(f "$out" .scope)" "K: its knownFailures setting was ignored, so a failure blocks as usual: the entry $wide matches" "knownFailures $wide: a catch-all is ignored"
done
eq "$(REPO_ROOT="$REPO"; kv '[{"path":"a/**","reason":"r"}]')" "list|a/**" "knownFailures: a narrow entry is kept"
out=$(gate "$REPO" "{\"checks\":[$(check K 'exit 1' '{"knownFailures":[{"path":"a/**","reason":"r"}]}')]}" code:a.ts)
lacks "$(f "$out" .scope)" "no longer fail" "knownFailures on a failure: not called stale"
out=$(gate "$REPO" "{\"checks\":[$(check K true '{"paths":["nowhere/**"],"knownFailures":[{"path":"a/**","reason":"r"}]}')]}" code:a.ts)
lacks "$(f "$out" .scope)" "no longer fail" "knownFailures on a skipped check: not called stale"

# diffCommand (R5): used when a base ref resolved, the whole-repo command otherwise.
DIFF=$(jq -nc --arg r "$RAN" '{name: "L", command: "echo whole > \($r)/L", diffCommand: "echo \"diff $MYSPEC_BASE_REF\" > \($r)/L", required: true}')
gate "$NESTED" "{\"checks\":[$DIFF]}" code:api/a.php >/dev/null
eq "$(cat "$RAN/L")" "diff $(git -C "$NESTED" merge-base HEAD main)" "diffCommand runs against MYSPEC_BASE_REF"
NOBASE="$ROOT/nobase"
mkdir -p "$NOBASE/.claude"
git_ init -q -b trunk "$NOBASE" && git_ -C "$NOBASE" commit -q --allow-empty -m init
GATE_HOME="$NOBASE" gate "$NOBASE" "{\"checks\":[$DIFF]}" code:a.ts >/dev/null
eq "$(cat "$RAN/L")" "whole" "without a base ref, the whole-repo command runs"

# The reader ships with the hook: when it fails, the gate blocks and records
# no verified event, instead of reading the file its own way.
mkdir -p "$ROOT/nolib"
out=$( (HOOK_LIB="$ROOT/nolib"; run_init; load_checks "$REPO/.claude/verification.json"; echo "not reached") )
has "$out" '"decision": "block"' "no reader: the gate blocks"
has "$out" "myspec lib missing, run /myspec:update" "no reader: the block says how to repair it"
lacks "$out" "not reached" "no reader: nothing runs after the block"
# A reader that is present but fails (a jq without --rawfile, jq 1.5) is not
# a missing lib: the block reports the reader's own error and what to check,
# and does not send the session to /myspec:update (#257 review).
REAL_JQ=$(command -v jq)
mkdir -p "$ROOT/oldjq"
# shellcheck disable=SC2016 # the wrapper's own "$@", expanded when it runs
printf '#!/bin/sh\nfor a in "$@"; do [ "$a" = --rawfile ] && { echo "jq: Unknown arguments: --rawfile" >&2; exit 2; }; done\nexec %s "$@"\n' "$REAL_JQ" > "$ROOT/oldjq/jq"
chmod +x "$ROOT/oldjq/jq"
# shellcheck disable=SC2030 # the wrapper is on PATH for this subshell only
# shellcheck disable=SC2031 # PATH set only for this subshell
out=$( (PATH="$ROOT/oldjq:$PATH"; run_init; load_checks "$REPO/.claude/verification.json"; echo "not reached") )
has "$out" '"decision": "block"' "failing reader: the gate still blocks"
has "$out" "Unknown arguments: --rawfile" "failing reader: the block carries the reader's own error"
has "$out" "jq is 1.6 or later" "failing reader: the block says what to check"
lacks "$out" "lib missing" "failing reader: not reported as a missing lib"
lacks "$out" "/myspec:update" "failing reader: update is not the fix"
lacks "$out" "not reached" "failing reader: nothing runs after the block"
# A jq that fails on the one call reading the checks (a build without regex
# support, which knownFailures needs) blocks: no check is skipped unseen.
mkdir -p "$ROOT/badjq"
# shellcheck disable=SC2016 # the wrapper's own "$@", expanded when it runs
printf '#!/bin/sh\ncase "$*" in *C_COUNT*) echo "jq: error: test/2 is not defined" >&2; exit 3 ;; esac\nexec %s "$@"\n' "$REAL_JQ" > "$ROOT/badjq/jq"
chmod +x "$ROOT/badjq/jq"
printf '{"checks":[%s]}\n' "$(check P true)" > "$REPO/.claude/verification.json"
# shellcheck disable=SC2030,SC2031 # PATH set only for this subshell
out=$( (PATH="$ROOT/badjq:$PATH"; run_init; run_checks "$REPO/.claude/verification.json"; echo "not reached") )
has "$out" '"decision": "block"' "failing parse: the gate blocks"
has "$out" "test/2 is not defined" "failing parse: the block carries jq's own error"
lacks "$out" "not reached" "failing parse: nothing runs after the block"
eq "$(ran P)" no "failing parse: no check runs"
SESSION_ID=unverified STATE_HOME="$REPO" VERIFY_ROOTS=("$REPO") NESTED_ROOTS=()
(GATE_DECIDED=1 GATE_UNVERIFIED=1; finish_run)
eq "$(session_events "$REPO" unverified)" "" "no reader: no verified event, so the checkout stays armed"

# runIn and the R8a refusal.
CONTAINERS='{"app":{"mountSource":".","mountTarget":"/var/www/html"}}'
mkdir -p "$ROOT/bin"
printf '#!/bin/sh\nexit 0\n' > "$ROOT/bin/docker"
chmod +x "$ROOT/bin/docker"
# shellcheck disable=SC2031 # the jq wrapper above was subshell-only on purpose
PATH="$ROOT/bin:$PATH"
EXEC="docker compose exec app make lint"
WD="printf '%s' \"\${MYSPEC_CHECK_WORKDIR-unset}\" > $RAN/wd; $EXEC"
out=$(gate "$NESTED" "{\"containers\":$CONTAINERS,\"checks\":[$(check X "$EXEC")]}" code:api/a.php)
eq "$(f "$out" '.unver | join(",")')" "X [in $NESTED]" "linked worktree: an exec without runIn is refused"
has "$(f "$out" .output)" "not run: unverifiable in a linked worktree" "linked worktree: the refusal says why"
eq "$(ran X)" no "linked worktree: the refused check never runs"
out=$(gate "$NESTED" "{\"containers\":$CONTAINERS,\"checks\":[$(check P "$WD" '{"runIn":"app"}')]}" code:api/a.php)
eq "$(ran P)$(cat "$RAN/wd")" "yes/var/www/html/.claude/worktrees/nested" "a runIn check is trusted without -w and gets its workdir"
out=$(MYSPEC_CHECK_WORKDIR=/stale gate "$REPO" "{\"checks\":[$(check Plain "$WD")]}" code:api/a.php)
eq "$(cat "$RAN/wd")" unset "no runIn: MYSPEC_CHECK_WORKDIR is not exported"
out=$(gate "$REPO" "{\"checks\":[$(check Skip true '{"runIn":"nope","paths":["web/**"]}')]}" code:api/a.php)
eq "$(f "$out" '.unver | length')" 0 "paths before runIn: a skipped check is not refused"
out=$(gate "$REPO" "{\"containers\":\"app\",\"checks\":[$(check R "$WD" '{"runIn":"app"}')]}" code:api/a.php)
has "$(f "$out" .output)" "ignoring verification.containers" "containers not an object: the reader's note is in the refusal"
eq "$(ran R)" no "containers not an object: the check never runs"

# record_duration: a check's time in the slow check ledger, with no wait here.
SLOW="$REPO/.claude/state/slow-checks.tsv"
filed() {  # filed <elapsed> <exit> <cap> -> the last row's fields, or none
  rm -f "$SLOW"
  (STATE_HOME=$REPO REPO_ROOT=$NESTED CHECK_CWD=api SESSION_ID=s AGENT_ID=a CAP_SENTINEL="$ROOT/no-sentinel"
    RUN_ELAPSED=$1 RUN_EXIT=$2 cap=$3; record_duration "make test")
  cut -f3-9 "$SLOW" 2>/dev/null | tr '\t' ' '
}
eq "$(filed 90 1 120)" "key=(api) make test ms=90000 exit=1 via=stop session=s agent=a branch=feat-nested" "a check's time is filed with the main checkout"
has "$(filed 120 124 120)" "exit=timeout" "a check the cap ended is filed as a timeout"
eq "$(filed 4 0 120)" "" "a check under 5 s is not filed"

# The budget in run_checks (R13): a spent budget runs nothing; a short one
# caps the running check at what is left and leaves the rest unrun.
out=$(GATE_DEADLINE=$(( $(date +%s) - 1 )) gate "$REPO" "{\"checks\":[$(check one true),$(check two true)]}" code:a.ts)
eq "$(ran one)$(ran two)" nono "budget spent: no check starts"
eq "$(f "$out" '.notrun | join(",")')" one,two "budget spent: every check is reported not run"
eq "$(f "$out" '.ran')|$(f "$out" '.output')" "0|" "budget spent: nothing ran, nothing failed"
# Here the 2 s budget starts at the first check, not at run_init: the work
# before it (the settings reader, the jq calls per check) can take seconds
# on a loaded machine and would spend the budget first (#754). The stub only
# moves the start; the deadline sum is tested with the init above.
first_check_budget() {
  [ -s "$ROOT/deadline" ] || printf '%s' $(( $(date +%s) + GATE_BUDGET_SECONDS )) > "$ROOT/deadline"
  local r=$(( $(cat "$ROOT/deadline") - $(date +%s) ))
  [ "$r" -gt 0 ] || r=0
  printf '%s' "$r"
}
START=$(date +%s)
# shellcheck disable=SC2317,SC2329 # run_checks calls it, inside gate
out=$(gate_remaining() { first_check_budget; }
  MYSPEC_GATE_BUDGET_SECONDS=2 gate "$REPO" "{\"checks\":[$(check slow 'sleep 30'),$(check after true)]}" code:a.ts)
[ $(( $(date +%s) - START )) -lt 20 ] && ok || fail "budget: the running check is capped at what is left"
# What is left is 1 or 2 s, by where the second boundary falls.
has "$(f "$out" '.timed | join(",")')" "slow (at the gate budget, " "budget: the capped check is a timeout at the budget"
has "$(f "$out" .output)" "s, the rest of the gate budget] " "budget: the timeout says the budget cut it"
eq "$(ran after)" no "budget: the next check does not start"
eq "$(f "$out" '.notrun | join(",")')" after "budget: the next check is reported not run"
fi  # part 2

if part 1; then
# --- the capped runner (R7, docs/verify-check-escapes.md) ------------------------------------------
export MYSPEC_CHECK_CAP_SECONDS=1
# shellcheck disable=SC2016 # expanded by the check, not here
out=$(gate "$REPO" "{\"checks\":[$(check env 'printf "%s %s" "$MYSPEC_STOP_HOOK_ACTIVE" "$MYSPEC_CHECK_RUN_ID" > '"$RAN"'/env')]}" code:a.ts)
has "$(cat "$RAN/env")" "1 myspec-" "the check sees MYSPEC_STOP_HOOK_ACTIVE and its MYSPEC_CHECK_RUN_ID"

# A cap well above the run: an exit 124 at the cap's second would be
# ambiguous without perl (capped).
out=$(MYSPEC_CHECK_CAP_SECONDS=5 gate "$REPO" "{\"checks\":[$(check red 'echo boom; exit 124')]}" code:a.ts)
eq "$(f "$out" '.failed | join(",")')$(f "$out" '.timed | length')" red0 "a fast exit 124 is a failure, not a timeout"

out=$(gate "$REPO" '{"checks":[{"name":"long","command":"head -c 5000 /dev/zero | tr \"\\\\0\" x; echo; echo TAIL-MARKER; exit 1","required":true}]}' code:a.ts)
has "$(f "$out" .output)" TAIL-MARKER "long output keeps its last line"

START=$(date +%s)
out=$(gate "$REPO" "{\"checks\":[$(check leaky "sh -c 'echo \$\$ > $PIDS/leftover; exec sleep 30' & echo done")]}" code:a.ts)
[ $(( $(date +%s) - START )) -lt 6 ] && ok || fail "a passing check's leftover child does not hold the run"
eq "$(f "$out" '.failed | length')" 0 "a passing check that leaves a child still passes"
sleep 1
alive leftover && fail "a passing check's leftover child is killed" || ok

START=$(date +%s)
out=$(gate "$REPO" "{\"checks\":[$(check detached "perl -MPOSIX -e 'setsid; open(my \$f, q(>), q($PIDS/detached)); print \$f \$\$; close \$f; exec q(sleep), 30' & wait")]}" code:a.ts)
[ $(( $(date +%s) - START )) -lt 8 ] && ok || fail "a grandchild outside the group does not hold the run"
eq "$(f "$out" '.timed | join(",")')" detached "the detached check times out"
has "$(f "$out" .output)" "No cleanup declared" "a timeout without cleanup says what may still run"

out=$(gate "$REPO" '{"checks":[{"name":"remote","command":"sleep 30","cleanup":"echo cleanup-said-no; exit 3","required":true}]}' code:a.ts)
has "$(f "$out" .output)" "Cleanup failed (exit 3)" "a failing cleanup is reported with its exit code"
has "$(f "$out" .output)" "cleanup-said-no" "a failing cleanup's output is shown"
START=$(date +%s)
out=$(gate "$REPO" '{"checks":[{"name":"remote","command":"sleep 30","cleanup":"sleep 30","required":true}]}' code:a.ts)
has "$(f "$out" .output)" "Cleanup timed out after 1s" "a slow cleanup is capped with the check cap"
[ $(( $(date +%s) - START )) -lt 10 ] && ok || fail "the cleanup cap bounds the wait"

rm -f "$ROOT/cleanup.ran"
gate "$REPO" "{\"checks\":[{\"name\":\"red\",\"command\":\"exit 1\",\"cleanup\":\"touch $ROOT/cleanup.ran\",\"required\":true},{\"name\":\"green\",\"command\":\"true\",\"cleanup\":\"touch $ROOT/cleanup.ran\",\"required\":true}]}" code:a.ts >/dev/null
[ -e "$ROOT/cleanup.ran" ] && fail "cleanup does not run for a check that exited on its own" || ok

export MYSPEC_CHECK_CAP_SECONDS=3
out=$(gate "$REPO" "{\"checks\":[{\"name\":\"a\",\"command\":\"perl -MPOSIX -e 'exit 0 if fork; setsid; open(my \$f, q(>), q($PIDS/writer)); print \$f \$\$; close \$f; \$| = 1; for (1 .. 100) { print qq(LEAK-\$_\\\\n); select(undef, undef, undef, 0.1) }'; echo a-ok\",\"required\":true},{\"name\":\"b\",\"command\":\"sleep 1; echo b-own-output; exit 1\",\"required\":true}]}" code:a.ts)
has "$(f "$out" .output)" b-own-output "the failing check's own output is reported"
lacks "$(f "$out" .output)" LEAK "a detached writer from an earlier check does not reach a later check's output"
unset MYSPEC_CHECK_CAP_SECONDS

# Without perl, the GNU timeout fallback also kills a finished check's leftovers.
TIMEOUT_BIN=$(command -v gtimeout || command -v timeout || true)
if [ -n "$TIMEOUT_BIN" ] && grep -q 'GNU coreutils' <<< "$("$TIMEOUT_BIN" --version 2>/dev/null)"; then
  NOPERL="$ROOT/noperl-bin"
  mkdir -p "$NOPERL"
  IFS=: read -ra PATH_DIRS <<< "$PATH"
  # One ln per directory; a name that is there already stays, as in a PATH.
  for d in "${PATH_DIRS[@]}"; do ln -s "$d"/* "$NOPERL"/ 2>/dev/null; done
  rm -f "$NOPERL"/perl*
  rm -f "$PIDS/leftover"
  START=$(date +%s)
  out=$(PATH="$NOPERL" MYSPEC_CHECK_CAP_SECONDS=2 gate "$REPO" "{\"checks\":[$(check leaky "sh -c 'echo \$\$ > $PIDS/leftover; exec sleep 30' & echo done")]}" code:a.ts)
  eq "$(f "$out" '.failed | length')" 0 "no-perl: a passing check that leaves a child still passes"
  [ $(( $(date +%s) - START )) -lt 6 ] && ok || fail "no-perl: a leftover child does not hold the run"
  sleep 1
  alive leftover && fail "no-perl: a passing check's leftover child is killed" || ok
else
  printf 'SKIP  no-perl fallback: GNU timeout not installed\n' >&2
fi
fi  # part 1

if part 3; then
# --- checkout_lock (R13, R16) -------------------------------------------------------
# A plain directory as the state home: the lock sits in its .claude/state/locks.
LOCKHOME="$ROOT/lockhome"
mkdir -p "$LOCKHOME"
lockdir() { printf '%s/.claude/state/locks/verify-%s' "$LOCKHOME" "$(printf '%s' "$1" | cksum | cut -d' ' -f1)"; }
dead_pid() { sh -c 'exit 0' & local p=$!; wait "$p" 2>/dev/null; printf '%s' "$p"; }
stale_lock() { local d; d=$(lockdir "$1"); rm -rf "$d" "$d.takeover"; mkdir -p "$d"; dead_pid > "$d/pid"; }

# A lock whose holder is gone is taken over and holds this shell's pid.
stale_lock one
out=$(STATE_HOME="$LOCKHOME"; gate_budget_init; checkout_lock one; printf '%s|%s' "$CHECKOUT_LOCK" "$(cat "$CHECKOUT_LOCK/pid")"; checkout_unlock)
eq "$out" "$(lockdir one)|$$" "a lock with a dead holder is taken over"
[ -d "$(lockdir one)" ] && fail "checkout_unlock removes its own lock" || ok

# A live holder is waited for until the budget runs out, then the checks go
# ahead unlocked and the lock is left alone.
d=$(lockdir live); mkdir -p "$d"; printf '%s\n' "$$" > "$d/pid"
out=$(STATE_HOME="$LOCKHOME" MYSPEC_GATE_BUDGET_SECONDS=1; gate_budget_init; checkout_lock live; printf '[%s]' "$CHECKOUT_LOCK")
eq "$out" "[]" "a live holder's lock is not taken"
eq "$(cat "$d/pid")" "$$" "a live holder's lock keeps its pid"

# A lock with no pid yet is a holder still starting; one older than 10 s is a
# holder that died before writing it, and is taken over.
d=$(lockdir nopid); mkdir -p "$d"
out=$(STATE_HOME="$LOCKHOME" MYSPEC_GATE_BUDGET_SECONDS=1; gate_budget_init; checkout_lock nopid; printf '[%s]' "$CHECKOUT_LOCK")
eq "$out" "[]" "a fresh lock with no pid is not taken"
touch -t "$(date -r $(( $(date +%s) - 60 )) +%Y%m%d%H%M.%S 2>/dev/null || date -d @$(( $(date +%s) - 60 )) +%Y%m%d%H%M.%S)" "$d"
out=$(STATE_HOME="$LOCKHOME" MYSPEC_GATE_BUDGET_SECONDS=5; gate_budget_init; checkout_lock nopid; printf '[%s]' "$CHECKOUT_LOCK"; checkout_unlock)
eq "$out" "[$d]" "a lock with no pid, older than 10 s, is taken over"

# A mkdir that reports success on a directory that already exists (uutils
# coreutils 0.10, the default on Ubuntu 26.04, does under contention) does
# not let a waiter take a live holder's lock: the pid file is the claim.
d=$(lockdir loosemkdir); rm -rf "$d"; mkdir -p "$d"; printf '%s\n' "$PPID" > "$d/pid"
out=$(mkdir() { command mkdir -p "$@" 2>/dev/null; return 0; }; STATE_HOME="$LOCKHOME" MYSPEC_GATE_BUDGET_SECONDS=1; gate_budget_init; checkout_lock loosemkdir; printf '[%s]' "$CHECKOUT_LOCK")
eq "$out" "[]" "a mkdir that succeeds on an existing lock does not take it"
eq "$(cat "$d/pid")" "$PPID" "a mkdir that succeeds on an existing lock leaves its pid"
rm -rf "$d"

# A lock or mutex removed between the existence check and the age check
# (mtime_of prints 0 for a missing path) is not judged stale: removing it
# would remove the fresh one another waiter has just made in its place.
d=$(lockdir vanish); rm -rf "$d" "$d.takeover"; mkdir -p "$d"; : > "$d.takeover"
out=$(mtime_of() { printf 0; }; checkout_lock_stale "$d" && printf stale || printf fresh)
eq "$out" fresh "a lock whose age reads as 0 (gone mid-check) is not stale"
(mtime_of() { printf 0; }; sleep() { :; }; checkout_takeover "$d")
[ -e "$d.takeover" ] && ok || fail "a takeover mutex whose age reads as 0 (gone mid-check) is not removed"
rm -rf "$d" "$d.takeover"

# A lock released and taken anew between reading its pid and testing it
# (#959): cat hands out the dead pid, and this process holds the lock by the
# time the pid is tested. The swap waits for the look under the mutex.
stale_lock swapped; d=$(lockdir swapped)
# shellcheck disable=SC2317,SC2329 # called by the takeover
(cat() { command cat "$@"; if [ -e "$d.takeover" ] && [ "$1" = "$d/pid" ]; then printf '%s\n' "$$" > "$d/pid"; fi; }
  checkout_takeover "$d")
eq "$(cat "$d/pid" 2>/dev/null)" "$$" "checkout_takeover leaves a lock taken anew since its pid was read"
stale_lock swapped
checkout_takeover "$d"
[ -e "$d" ] && fail "checkout_takeover removes the lock of a holder that is gone" || ok
rm -rf "$d"

# On a full disk the claim leaves an empty pid file and the takeover cannot
# claim its mutex: the wait still ends with the budget (R13, #970). Time is
# the count of waits: a lock is old after 10, the budget is 20, and 60 is
# past every limit.
# shellcheck disable=SC2317,SC2329 # called by checkout_lock
full_disk_lock() (
  waits=0
  sleep() { waits=$((waits + 1)); [ "$waits" -lt 60 ] || { printf endless; exit 0; }; }
  lock_older_than_10s() { [ "$waits" -gt 10 ]; }
  gate_remaining() { if [ "$waits" -lt 20 ]; then echo $((20 - waits)); else echo 0; fi; }
  claim_file() { [ -e "$1" ] || : > "$1"; return 1; }
  STATE_HOME="$LOCKHOME"
  checkout_lock "$1"
  printf '%s[%s]' "$waits" "$CHECKOUT_LOCK"
)
eq "$(full_disk_lock fulldisk)" "20[]" "a lock whose pid cannot be written waits no longer than the budget"
stale_lock fulldead
eq "$(full_disk_lock fulldead)" "20[]" "a dead holder's lock that cannot be taken over waits no longer than the budget"
for d in "$(lockdir fulldisk)" "$(lockdir fulldead)"; do rm -rf "$d" "$d.takeover"; done

# checkout_unlock leaves a lock that another holder now owns (its pid file
# no longer names this process).
stale_lock stolen
out=$(STATE_HOME="$LOCKHOME"; gate_budget_init; checkout_lock stolen; printf '1\n' > "$CHECKOUT_LOCK/pid"; checkout_unlock; cat "$(lockdir stolen)/pid" 2>/dev/null)
eq "$out" 1 "checkout_unlock leaves a lock whose pid file names another holder"

# Waiters started together against one dead-pid lock: each gets the lock in
# turn, never two at once. Each waiter is its own process, as each stop
# gate is, and marks its hold with an atomic mkdir.
# shellcheck disable=SC2016 # expanded by the inner shell, from its arguments
lock_waiter() {
  "$BASH" -c '
    . "$1/hook-core.sh"; . "$1/session-event.sh"; . "$1/stop-gate/run.sh"
    STATE_HOME=$2; gate_budget_init; checkout_lock race
    [ -n "$CHECKOUT_LOCK" ] || { echo unlocked >> "$3"; exit 0; }
    echo "take $$ pidfile=$(cat "$CHECKOUT_LOCK/pid" 2>&1)" >> "$3.trace"
    if mkdir "$3.held" 2>/dev/null; then sleep 0.2; rmdir "$3.held"; else echo overlap >> "$3"; fi
    echo held >> "$3"
    echo "release $$ pidfile=$(cat "$CHECKOUT_LOCK/pid" 2>&1)" >> "$3.trace"
    checkout_unlock' _ "$LIB" "$LOCKHOME" "$1" 2>> "$1.trace"
}
for trial in 1 2; do
  log="$ROOT/race-$trial"
  : > "$log"; : > "$log.trace"
  stale_lock race
  printf 'dead pid %s\n' "$(cat "$(lockdir race)/pid")" >> "$log.trace"
  wpids=()
  for _ in 1 2 3 4 5 6; do
    MYSPEC_GATE_BUDGET_SECONDS=30 lock_waiter "$log" &
    wpids+=("$!")
  done
  for p in "${wpids[@]}"; do wait "$p"; done
  eq "$(grep -c overlap "$log")" 0 "trial $trial: no two waiters hold a taken-over lock at once"
  eq "$(grep -c held "$log")" 6 "trial $trial: every waiter gets the lock in turn"
  grep -q overlap "$log" && sed 's/^/  trace: /' "$log.trace" >&2
done
[ -e "$(lockdir race).takeover" ] && fail "no takeover mutex is left behind" || ok
fi  # part 3

printf '\nstop-gate-run: %d passed, %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
