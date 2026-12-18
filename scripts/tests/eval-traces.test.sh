#!/usr/bin/env bash
# Deterministic tests for keeping the traces of failed eval runs (#712):
# scripts/evals/traces.mjs, and run.sh and summary.mjs around it.
#
# No model calls: `claude plugin eval` is a stub (MYSPEC_EVAL_CLAUDE) that
# writes one failing run, its directory left as --keep-temp leaves it.
#
# Usage: scripts/tests/eval-traces.test.sh

set -uo pipefail

SRC_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
T="$SRC_ROOT/scripts/evals/traces.mjs"
TMP=$(cd "$(mktemp -d)" && pwd -P)
trap 'chmod -R u+rwx "$TMP" 2>/dev/null; rm -rf "$TMP"' EXIT

pass=0 fail=0
ok() { pass=$((pass + 1)); echo "ok   $1"; }
nok() { fail=$((fail + 1)); echo "FAIL $1"; [ -n "${2:-}" ] && printf '%s\n' "$2" | sed 's/^/     /'; }
expect_eq() { if [ "$2" = "$3" ]; then ok "$1"; else nok "$1" "expected: [$3]"$'\n'"actual:   [$2]"; fi; }
expect_has() { if grep -qF -- "$3" <<< "$2"; then ok "$1"; else nok "$1" "missing [$3] in:"$'\n'"$2"; fi; }
gone() { if [ -e "$2" ]; then nok "$1" "still there: $2"; else ok "$1"; fi; }
there() { if [ -e "$2" ]; then ok "$1"; else nok "$1" "missing: $2"; fi; }

# kept_run <name> <text>: a run directory as --keep-temp leaves it, with a
# read-only part; its trace path on stdout.
kept_run() {
  local d="$TMP/kept/e-$1"
  mkdir -p "$d/out" "$d/sealed/x"
  printf '{"type":"result","result":"%s"}\n' "$2" > "$d/out/trace.jsonl"
  chmod 000 "$d/sealed"
  echo "$d/out/trace.jsonl"
}
run() { printf '{"score":%s,"passed":%s,"error":%s,"tracePath":"%s","graders":[]}' "$1" "$2" "$3" "$4"; }
trace_of() { jq -r --arg c "$2" --argjson i "$3" '.cases[] | select(.name == $c) | .arms.with[$i].tracePath' "$1"; }

# ------------------------------------------------------------ fixture
# case-a: passed, failed, errored and failed, errored but passed (a trigger
# case that ends at its max_turns by design). case-b sits in an infra-retry
# job of its own, as run.sh nests them. outside: a tracePath that is not a
# kept run directory, which must never be deleted.
fixture() {
  local R="$1" a1 a2 a3 a4 b1
  rm -rf "$TMP/kept"
  a1=$(kept_run a1 pass) a2=$(kept_run a2 FAILED-RUN) a3=$(kept_run a3 ERRORED-RUN) a4=$(kept_run a4 maxturns)
  b1=$(kept_run b1 RETRY-FAIL)
  mkdir -p "$R/sonnet/infra-retry/case-b" "$TMP/outside/out"
  echo keep > "$TMP/outside/out/trace.jsonl"
  cat > "$R/sonnet/aggregate-result.json" <<JSON
{"cases":[{"name":"case-a","arms":{"with":[$(run 1 true null "$a1"),$(run 0.5 false null "$a2"),$(run 0 false '"exit 1: boom"' "$a3"),$(run 1 true '"exit 1: Reached maximum number of turns (2)"' "$a4")]}},
 {"name":"case-c","arms":{"with":[$(run 0 false null "$TMP/outside/out/trace.jsonl")]}}]}
JSON
  cat > "$R/sonnet/infra-retry/case-b/aggregate-result.json" <<JSON
{"cases":[{"name":"case-b","arms":{"with":[$(run 0 false null "$b1")]}}]}
JSON
}

# ------------------------------------------------------------ keep
R="$TMP/r1"; fixture "$R"
out=$(node "$T" keep "$R" 2>&1); rc=$?
A="$R/sonnet/aggregate-result.json"
expect_eq "keep: exit 0" "$rc" "0"
expect_eq "keep: a failed run's trace is copied next to its results" "$(cat "$R/sonnet/traces/case-a-with-2.jsonl" 2>/dev/null)" '{"type":"result","result":"FAILED-RUN"}'
expect_eq "keep: an errored and failed run's trace is copied" "$(cat "$R/sonnet/traces/case-a-with-3.jsonl" 2>/dev/null)" '{"type":"result","result":"ERRORED-RUN"}'
expect_eq "keep: tracePath of the failed run points at the copy" "$(trace_of "$A" case-a 1)" "$R/sonnet/traces/case-a-with-2.jsonl"
expect_eq "keep: tracePath of the errored run points at the copy" "$(trace_of "$A" case-a 2)" "$R/sonnet/traces/case-a-with-3.jsonl"
gone "keep: a passed run's trace is not copied" "$R/sonnet/traces/case-a-with-1.jsonl"
gone "keep: an errored run that passed is not copied" "$R/sonnet/traces/case-a-with-4.jsonl"
expect_eq "keep: a nested job's trace goes next to its own results" "$(cat "$R/sonnet/infra-retry/case-b/traces/case-b-with-1.jsonl" 2>/dev/null)" '{"type":"result","result":"RETRY-FAIL"}'
for k in a1 a2 a3 a4 b1; do gone "keep: kept run directory e-$k is deleted, read-only part included" "$TMP/kept/e-$k"; done
there "keep: a tracePath outside a kept run directory is never deleted" "$TMP/outside/out/trace.jsonl"
expect_has "keep: reports what it kept" "$out" "kept 3 trace(s) of runs that did not pass"

# Idempotent: run.sh may call it twice (a trap after the normal pass).
out=$(node "$T" keep "$R" 2>&1); rc=$?
expect_eq "keep twice: exit 0" "$rc" "0"
expect_eq "keep twice: the copy is still the trace" "$(cat "$R/sonnet/traces/case-a-with-2.jsonl" 2>/dev/null)" '{"type":"result","result":"FAILED-RUN"}'
expect_eq "keep twice: tracePath still points at the copy" "$(trace_of "$A" case-a 1)" "$R/sonnet/traces/case-a-with-2.jsonl"

# --leave-passed (holistic mode): holistic.mjs still reads the passed runs.
R="$TMP/r2"; fixture "$R"
node "$T" keep "$R" --leave-passed >/dev/null 2>&1
there "keep --leave-passed: a passed run's directory stays for the judge" "$TMP/kept/e-a1"
there "keep --leave-passed: an errored run that passed stays for the judge" "$TMP/kept/e-a4"
gone "keep --leave-passed: a failed run's directory is still deleted" "$TMP/kept/e-a2"
there "keep --leave-passed: the failed run's trace is copied" "$R/sonnet/traces/case-a-with-2.jsonl"

# --all (MYSPEC_EVAL_KEEP_TRACES=all): every run's trace, for a passing one to compare.
R="$TMP/r4"; fixture "$R"
node "$T" keep "$R" --all >/dev/null 2>&1
there "keep --all: a passed run's trace is copied too" "$R/sonnet/traces/case-a-with-1.jsonl"
expect_eq "keep --all: tracePath of the passed run points at the copy" "$(trace_of "$R/sonnet/aggregate-result.json" case-a 0)" "$R/sonnet/traces/case-a-with-1.jsonl"
gone "keep --all: the passed run's directory is still deleted" "$TMP/kept/e-a1"

# A reused --out: a later failed run whose trace is gone must not take the
# earlier run's copy (review of #712).
R="$TMP/r5"; fixture "$R"
node "$T" keep "$R" >/dev/null 2>&1
cat > "$R/sonnet/aggregate-result.json" <<JSON
{"cases":[{"name":"case-a","arms":{"with":[$(run 1 true null "$TMP/kept/e-new1/out/trace.jsonl"),$(run 0 false null "$TMP/kept/e-new2/out/trace.jsonl")]}}]}
JSON
node "$T" keep "$R" >/dev/null 2>&1
expect_eq "keep: a stale copy from an earlier run is not attached to a new run" "$(trace_of "$R/sonnet/aggregate-result.json" case-a 1)" "$TMP/kept/e-new2/out/trace.jsonl"

# A trace that is already gone, and an unreadable aggregate: warn, never fail.
R="$TMP/r3"; fixture "$R"
chmod -R u+rwx "$TMP/kept/e-a2" && rm -rf "$TMP/kept/e-a2"
echo '{not json' > "$R/sonnet/infra-retry/case-b/aggregate-result.json"
out=$(node "$T" keep "$R" 2>&1); rc=$?
expect_eq "keep: a missing trace or bad aggregate still exits 0" "$rc" "0"
expect_has "keep: warns about the unreadable aggregate" "$out" "unreadable"
there "keep: the other failed run is still copied" "$R/sonnet/traces/case-a-with-3.jsonl"

# A copy that fails (a file stands where traces/ should be): warn, keep that
# run's directory and tracePath, and go on with the other aggregates.
R="$TMP/r6"; fixture "$R"
touch "$R/sonnet/traces"
out=$(node "$T" keep "$R" 2>&1); rc=$?
expect_eq "keep: a failed copy still exits 0" "$rc" "0"
expect_has "keep: warns about the failed copy" "$out" "traces: "
there "keep: a run whose copy failed keeps its directory" "$TMP/kept/e-a2/out/trace.jsonl"
expect_eq "keep: a run whose copy failed keeps its tracePath" "$(trace_of "$R/sonnet/aggregate-result.json" case-a 1)" "$TMP/kept/e-a2/out/trace.jsonl"
there "keep: the next aggregate is still handled" "$R/sonnet/infra-retry/case-b/traces/case-b-with-1.jsonl"

# ------------------------------------------------------------ summary
R="$TMP/r1"
out=$(node "$SRC_ROOT/scripts/evals/summary.mjs" "$R" 0.8 2>&1)
expect_has "summary: lists the kept trace of a failed run" "$out" "$R/sonnet/traces/case-a-with-2.jsonl"
if grep -qF "$TMP/outside" <<< "$out"; then nok "summary: lists only traces it kept"; else ok "summary: lists only traces it kept"; fi

# ------------------------------------------------------------ run.sh
dry() { MYSPEC_EVALS_DRY_RUN=1 "$SRC_ROOT/scripts/evals/run.sh" --mode full --runs 1 --models sonnet --case spec-review-planted-flaws --out "$TMP/dry" 2>&1; }
expect_has "run.sh: every invocation keeps its run directories" "$(MYSPEC_EVAL_HOLISTIC=0 dry)" "--keep-temp"
out=$(MYSPEC_EVALS_DRY_RUN=1 MYSPEC_EVAL_KEEP_TRACES=bogus "$SRC_ROOT/scripts/evals/run.sh" --mode full --runs 1 --models sonnet --case spec-review-planted-flaws --out "$TMP/dry2" 2>&1); rc=$?
expect_eq "run.sh: an unknown MYSPEC_EVAL_KEEP_TRACES value is refused" "$rc" "2"

STUB="$TMP/stub-claude"
cat > "$STUB" <<'SH'
#!/usr/bin/env bash
if [ "${1:-} ${2:-}" = "auth status" ]; then echo '{"loggedIn": true}'; exit 0; fi
if [ "${1:-} ${2:-}" = "plugin eval" ]; then
  out="" case_name=""
  while [ $# -gt 0 ]; do
    case "$1" in --output-dir) out="$2"; shift ;; --case) case_name="$2"; shift ;; esac
    shift
  done
  d="$STUB_KEPT/e-run$RANDOM"; mkdir -p "$d/out" "$out"
  printf '{"type":"result","result":"STUB-FAIL"}\n' > "$d/out/trace.jsonl"
  printf '{"durationSeconds":1,"partial":false,"suite":{"modelOverride":"sonnet"},"cases":[{"name":"%s","graders":[{"name":"g","passed":false}],"arms":{"with":[{"score":0,"passed":false,"costUsd":0.01,"error":null,"tracePath":"%s","graders":[{"name":"g","passed":false}]}]}}]}\n' \
    "$case_name" "$d/out/trace.jsonl" > "$out/aggregate-result.json"
  exit 1
fi
exit 0
SH
chmod +x "$STUB"
mkdir -p "$TMP/stubkept"
export MYSPEC_EVAL_CLAUDE="$STUB" STUB_KEPT="$TMP/stubkept" MYSPEC_EVAL_PROBE_URL="file:///dev/null"
unset MYSPEC_EVALS_STRICT MYSPEC_EVALS_DRY_RUN MYSPEC_EVAL_THRESHOLD MYSPEC_EVAL_MAX_COST_USD MYSPEC_EVAL_ABLATION MYSPEC_EVAL_HOLISTIC
out=$("$SRC_ROOT/scripts/evals/run.sh" --mode full --runs 1 --models sonnet --case spec-review-planted-flaws --out "$TMP/e2e" 2>&1); rc=$?
expect_eq "run.sh end to end: below threshold is report only" "$rc" "0"
expect_eq "run.sh end to end: the failed run's trace is kept in the results" "$(cat "$TMP/e2e/sonnet/spec-review-planted-flaws/traces/spec-review-planted-flaws-with-1.jsonl" 2>/dev/null)" '{"type":"result","result":"STUB-FAIL"}'
expect_has "run.sh end to end: the summary names the kept trace" "$out" "$TMP/e2e/sonnet/spec-review-planted-flaws/traces/spec-review-planted-flaws-with-1.jsonl"
expect_eq "run.sh end to end: no kept run directory is left" "$(find "$TMP/stubkept" -mindepth 1 -maxdepth 1 | wc -l | tr -d ' ')" "0"

# Stopped: run.sh's background jobs ignore SIGINT (non-interactive bash) and
# outlive a TERM to run.sh, so the trap must stop them and wait for the result
# they write on SIGTERM before it copies traces (code review of #712). The test
# sends TERM (screen_cleanup, a cancelled CI job): bash drops a SIGINT sent to
# its pid alone while a foreground child runs.

STUB2="$TMP/stub-claude-slow"
cat > "$STUB2" <<'SH'
#!/usr/bin/env bash
if [ "${1:-} ${2:-}" = "auth status" ]; then echo '{"loggedIn": true}'; exit 0; fi
if [ "${1:-} ${2:-}" = "plugin eval" ]; then
  out="" case_name=""
  while [ $# -gt 0 ]; do
    case "$1" in --output-dir) out="$2"; shift ;; --case) case_name="$2"; shift ;; esac
    shift
  done
  d="$STUB_KEPT/e-slow$RANDOM"; mkdir -p "$d/out" "$out"
  printf '{"type":"result","result":"STOPPED"}\n' > "$d/out/trace.jsonl"
  finish() {
    sleep 1   # a result written a moment after the signal
    printf '{"partial":true,"suite":{"modelOverride":"sonnet"},"cases":[{"name":"%s","graders":[{"name":"g","passed":false}],"arms":{"with":[{"score":0,"passed":false,"costUsd":0.01,"error":"interrupted","tracePath":"%s","graders":[{"name":"g","passed":false}]}]}}]}\n' \
      "$case_name" "$d/out/trace.jsonl" > "$out/aggregate-result.json"
    exit 143
  }
  trap finish TERM
  sleep 30 & wait
  exit 0
fi
exit 0
SH
chmod +x "$STUB2"
rm -rf "$TMP/stubkept"; mkdir -p "$TMP/stubkept"
MYSPEC_EVAL_CLAUDE="$STUB2" "$SRC_ROOT/scripts/evals/run.sh" --mode full --runs 1 --models sonnet --case spec-review-planted-flaws --out "$TMP/int" >/dev/null 2>&1 &
rpid=$!
for _ in $(seq 1 50); do [ -n "$(find "$TMP/stubkept" -mindepth 1 -maxdepth 1 2>/dev/null)" ] && break; sleep 0.2; done
sleep 0.5
kill -TERM "$rpid"
wait "$rpid" 2>/dev/null
expect_eq "stopped: the stopped run's trace is kept" "$(cat "$TMP/int/sonnet/spec-review-planted-flaws/traces/spec-review-planted-flaws-with-1.jsonl" 2>/dev/null)" '{"type":"result","result":"STOPPED"}'
expect_eq "stopped: no kept run directory is left" "$(find "$TMP/stubkept" -mindepth 1 -maxdepth 1 | wc -l | tr -d ' ')" "0"
pkill -f "$STUB2" 2>/dev/null

echo
echo "$pass passed, $fail failed"
[ "$fail" = 0 ]
