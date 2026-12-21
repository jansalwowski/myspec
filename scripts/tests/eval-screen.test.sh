#!/usr/bin/env bash
# Deterministic tests for scripts/evals/run.sh --mode screen (#587): the
# changed cases on the base commit and on HEAD, 2 runs each, a third only
# where a large gap is still possible, and the fixed-run A/B (--runs N).
#
# No model calls: `claude` is a stub (MYSPEC_EVAL_CLAUDE) that honours --runs
# and passes or fails each run by the pattern the plugin under test lists in
# its `behaviour` file (one line per case, P or F per run, in order).
#
# Usage: scripts/tests/eval-screen.test.sh

set -uo pipefail

SRC_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
TMP=$(cd "$(mktemp -d)" && pwd -P)
trap 'rm -rf "$TMP"' EXIT

pass=0 fail=0
ok() { pass=$((pass + 1)); echo "ok   $1"; }
nok() { fail=$((fail + 1)); echo "FAIL $1"; [ -n "${2:-}" ] && printf '%s\n' "$2" | sed 's/^/     /'; }
expect_eq() { if [ "$2" = "$3" ]; then ok "$1"; else nok "$1" "expected: [$3]"$'\n'"actual:   [$2]"; fi; }
expect_has() { if grep -qF -- "$3" <<< "$2"; then ok "$1"; else nok "$1" "missing [$3] in:"$'\n'"$2"; fi; }
expect_lacks() { if grep -qF -- "$3" <<< "$2"; then nok "$1" "unexpected [$3] in:"$'\n'"$2"; else ok "$1"; fi; }

# ------------------------------------------------------------ stub claude

STUB="$TMP/stub-claude"
STUB_LOG="$TMP/stub.log"
COUNTERS="$TMP/counters"
mkdir -p "$COUNTERS"
cat > "$STUB" <<'SH'
#!/usr/bin/env bash
if [ "${1:-} ${2:-}" = "auth status" ]; then echo '{"loggedIn": true}'; exit 0; fi
[ "${1:-} ${2:-}" = "plugin eval" ] || exit 0
plugin="$3" out="" case_name="" model="-" runs=1
shift 3
while [ $# -gt 0 ]; do
  case "$1" in
    --output-dir) out="$2"; shift ;;
    --case) case_name="$2"; shift ;;
    --model) model="$2"; shift ;;
    --runs) runs="$2"; shift ;;
  esac
  shift
done
side=$(sed -n 's/^side=//p' "$plugin/behaviour")
pattern=$(sed -n "s/^$case_name=//p" "$plugin/behaviour")
echo "$side $model $case_name runs=$runs" >> "$STUB_LOG"
round=round1; s="${STUB_SLEEP:-}"
case "$out" in */round2-*) round=round2; s="${STUB_SLEEP_ROUND2:-$s}" ;; esac
# STUB_DEADLINE_LOG: the deadline run.sh gave this round's invocation.
[ -n "${STUB_DEADLINE_LOG:-}" ] && echo "$round ${MYSPEC_EVAL_DEADLINE_SECONDS:-}" >> "$STUB_DEADLINE_LOG"
# STUB_SLEEP: every invocation; STUB_SLEEP_ROUND2 replaces it in round 2.
if [ -n "$s" ]; then
  trap 'kill "$!" 2>/dev/null; exit 143' TERM
  sleep "$s" & wait "$!"
  trap - TERM
fi
# STUB_ERROR_CASE: every run of that case ends in an API error (retries too).
err=null
[ "$case_name" = "${STUB_ERROR_CASE:-}" ] && err='"exit 1: API Error: Connection refused"'
# Each side and case continues its pattern where the last invocation stopped.
counter="$COUNTERS/$side-$model-$case_name"
i=$(cat "$counter" 2>/dev/null || echo 0)
arms=""
for _ in $(seq 1 "$runs"); do
  c="${pattern:$((i % ${#pattern})):1}"
  i=$((i + 1))
  if [ "$c" = P ]; then p=true s=1; else p=false s=0; fi
  arms="$arms${arms:+,}{\"score\":$s,\"costUsd\":0.01,\"judgeCostUsd\":0,\"durationSeconds\":1,\"error\":$err,\"graders\":[{\"name\":\"g\",\"passed\":$p}]}"
done
echo "$i" > "$counter"
mkdir -p "$out"
cat > "$out/aggregate-result.json" <<JSON
{"schemaVersion":1,"durationSeconds":1,"partial":$([ "$side $case_name" = "${STUB_PARTIAL:-}" ] && echo true || echo false),"suite":{"modelOverride":"$model","judgeModel":"sonnet"},
 "cases":[{"name":"$case_name","graders":[{"name":"g","type":"tool_used"}],"arms":{"with":[$arms]}}]}
JSON
exit 0
SH
chmod +x "$STUB"
export STUB_LOG COUNTERS MYSPEC_EVAL_CLAUDE="$STUB"
unset MYSPEC_EVALS_STRICT MYSPEC_SKIP_EVALS MYSPEC_EVALS_DRY_RUN MYSPEC_EVAL_THRESHOLD \
  MYSPEC_EVAL_DEADLINE_SECONDS MYSPEC_EVAL_MAX_COST_USD MYSPEC_EVAL_CONCURRENCY CLAUDECODE MYSPEC_EVALS_IN_AGENT
export MYSPEC_EVAL_PROBE_URL="file:///dev/null"

# ------------------------------------------------------- synthetic repo
# Base commit: `behaviour` says how each case does on the base plugin. The
# branch changes skills/alpha (every case is tagged skill:alpha) and the
# behaviour on HEAD.

REPO="$TMP/repo"
mkdir -p "$REPO"
cd "$REPO" || exit 1
git init -q -b main .
git config user.email t@t
git config user.name t
git config commit.gpgsign false
mkdir -p scripts/evals skills/alpha
cp "$SRC_ROOT/scripts/evals/run.sh" "$SRC_ROOT/scripts/evals/summary.mjs" "$SRC_ROOT/scripts/evals/results.mjs" \
  "$SRC_ROOT/scripts/evals/screen.mjs" scripts/evals/ 2>/dev/null
chmod +x scripts/evals/run.sh
echo alpha > skills/alpha/SKILL.md
mkdir -p evals && cp "$SRC_ROOT/evals/grants.txt" evals/
for c in case-fix case-break case-same case-mixed case-flip case-ab-gap case-ab-noise; do
  mkdir -p "evals/$c"
  printf -- '---\ntags: [skill:alpha, trigger, regression]\n---\n\nprompt\n' > "evals/$c/prompt.md"
  printf 'schema_version: "1.1"\nname: %s\n' "$c" > "evals/$c/case.yaml"
done
cat > behaviour <<'EOF'
side=base
case-fix=F
case-break=P
case-same=P
case-mixed=PF
case-flip=FFP
case-ab-gap=PPPPPPPPPPPPPFF
case-ab-noise=PPPPPPPPPPPPPPF
EOF
git add -A
git commit -qm base
BASE=$(git rev-parse HEAD)
git checkout -q -b feat
echo changed >> skills/alpha/SKILL.md
cat > behaviour <<'EOF'
side=head
case-fix=P
case-break=F
case-same=P
case-mixed=P
case-flip=P
case-ab-gap=P
case-ab-noise=P
EOF
git commit -qam change
RUN="$REPO/scripts/evals/run.sh"

runs_of() {  # runs_of <side> <case>: total runs the stub made
  awk -v s="$1" -v c="$2" '$1 == s && $3 == c { sub(/runs=/, "", $4); t += $4 } END { print t + 0 }' "$STUB_LOG"
}
row() { printf '%s\n' "$1" | grep -E "^$2 "; }

echo "# screen: 2 runs a side, a third only where a large gap is still possible"
: > "$STUB_LOG"
out=$("$RUN" --mode screen --base "$BASE" --case 'case-@(fix|break|same|mixed|flip)' --out "$TMP/s1" 2>&1); rc=$?
expect_eq "report-only: exit 0" "$rc" 0
expect_has "header names the mode and base" "$out" "mode=screen"
for c in case-fix case-break case-flip; do
  expect_eq "$c: 2/2 against 0/2 after round 1, so a third run each side" "$(runs_of base $c) $(runs_of head $c)" "3 3"
done
for c in case-same case-mixed; do
  expect_eq "$c: no large gap possible after 2 runs, stops there" "$(runs_of base $c) $(runs_of head $c)" "2 2"
done
expect_has "case-fix: HEAD better" "$(row "$out" case-fix)" "better"
expect_has "case-break: HEAD worse" "$(row "$out" case-break)" "worse"
expect_has "case-flip: the third base run passed, inconclusive" "$(row "$out" case-flip)" "inconclusive"
expect_has "case-same: inconclusive" "$(row "$out" case-same)" "inconclusive"
expect_has "case-mixed: inconclusive" "$(row "$out" case-mixed)" "inconclusive"
expect_has "pass marks per side" "$(row "$out" case-fix)" "FFF"
expect_has "states the large-gap rule" "$out" "3.1%"
expect_has "inconclusive cases get the 15-run A/B command" "$out" "--mode screen --runs 15 --case '@(case-flip|case-mixed|case-same)'"
expect_eq "the temporary base worktree is removed" "$(git worktree list | wc -l | tr -d ' ')" 1
expect_eq "HEAD is untouched" "$(git rev-parse --abbrev-ref HEAD)" feat

echo "# strict: a worse case exits 1"
: > "$STUB_LOG"; rm -f "$COUNTERS"/*
out=$(MYSPEC_EVALS_STRICT=1 "$RUN" --mode screen --base "$BASE" --case case-break --out "$TMP/s2" 2>&1); rc=$?
expect_eq "strict + worse: exit 1" "$rc" 1
: > "$STUB_LOG"; rm -f "$COUNTERS"/*
out=$(MYSPEC_EVALS_STRICT=1 "$RUN" --mode screen --base "$BASE" --case case-same --out "$TMP/s3" 2>&1); rc=$?
expect_eq "strict + inconclusive: exit 0" "$rc" 0

echo "# fixed-run A/B: --runs N, no early stop, P007's 1-in-10 rule"
: > "$STUB_LOG"; rm -f "$COUNTERS"/*
out=$("$RUN" --mode screen --runs 15 --base "$BASE" --case 'case-ab-*' --out "$TMP/ab" 2>&1); rc=$?
expect_eq "A/B: exit 0" "$rc" 0
expect_eq "A/B: 15 runs a side in one round" "$(runs_of base case-ab-gap) $(runs_of head case-ab-gap) $(grep -c case-ab-gap "$STUB_LOG")" "15 15 2"
expect_has "A/B: 13/15 against 15/15 is a gap over 1 in 10" "$(row "$out" case-ab-gap)" "better"
expect_has "A/B: 14/15 against 15/15 is within the noise" "$(row "$out" case-ab-noise)" "no clear gap"
expect_lacks "A/B: no further A/B suggested" "$out" "--runs 15 --case"

echo "# dry run and refusals"
: > "$STUB_LOG"
out=$(MYSPEC_EVALS_DRY_RUN=1 "$RUN" --mode screen --base "$BASE" --out "$TMP/dry" 2>&1); rc=$?
expect_eq "dry run: exit 0" "$rc" 0
expect_eq "dry run: no eval" "$(wc -l < "$STUB_LOG" | tr -d ' ')" 0
expect_has "dry run: shows the round-1 runs" "$out" "--runs 2"
expect_has "dry run: names the base side" "$out" "base ${BASE:0:12}"
expect_eq "dry run: no worktree made" "$(git worktree list | wc -l | tr -d ' ')" 1
out=$("$RUN" --mode screen --plugin-dir /tmp --out "$TMP/pd" 2>&1); rc=$?
expect_eq "--plugin-dir with screen: exit 2" "$rc" 2
out=$("$RUN" --mode screen --runs 1 --out "$TMP/r1" 2>&1); rc=$?
expect_eq "--runs below 2 with screen: exit 2" "$rc" 2

echo "# review fixes on #645"
: > "$STUB_LOG"; rm -f "$COUNTERS"/*
out=$(STUB_PARTIAL="head case-same" "$RUN" --mode screen --base "$BASE" --case 'case-@(fix|same)' --out "$TMP/f1" 2>&1); rc=$?
expect_has "a partial result: the other case still gets its verdict" "$(row "$out" case-fix)" "better"
expect_has "a partial result: its case has no data" "$(row "$out" case-same)" "no data"
expect_has "a partial result: the skipped file is named" "$out" "skipped "

: > "$STUB_LOG"; rm -f "$COUNTERS"/*
out=$(STUB_ERROR_CASE=case-same "$RUN" --mode screen --base "$BASE" --case 'case-@(fix|same)' --out "$TMP/f2" 2>&1); rc=$?
expect_eq "an error on another case: exit 2" "$rc" 2
expect_eq "an error on another case: the 2/2-vs-0/2 case still gets its third run" "$(runs_of base case-fix) $(runs_of head case-fix)" "3 3"
expect_has "an error on another case: and its verdict" "$(row "$out" case-fix)" "better"

: > "$STUB_LOG"; rm -f "$COUNTERS"/*
out=$("$RUN" --mode screen --base "$BASE" --models sonnet,haiku --case 'case-@(fix|same)' --out "$TMP/f3" 2>&1); rc=$?
expect_eq "two models: a round-2 dir each" "$(cd "$TMP/f3/head" && ls -d round2-*/ | tr -d / | tr '\n' ' ')" "round2-haiku round2-sonnet "
expect_has "two models: one A/B command per model, sonnet's without --models" "$out" "--case 'case-same' --base ${BASE:0:12}"
expect_has "two models: haiku's names its model" "$out" "--case 'case-same' --base ${BASE:0:12} --models haiku"

# Round 1 sleeps 1 s, well inside the 5 s deadline even on a slow runner
# (#744); round 2 would sleep 30 s, so the deadline always cuts it short. The
# deadline each round got is logged, so no check depends on timing.
: > "$STUB_LOG"; rm -f "$COUNTERS"/*; : > "$TMP/deadlines"
start=$(date +%s)
out=$(MYSPEC_EVAL_DEADLINE_SECONDS=5 STUB_SLEEP=1 STUB_SLEEP_ROUND2=30 STUB_DEADLINE_LOG="$TMP/deadlines" \
  "$RUN" --mode screen --base "$BASE" --case case-fix --out "$TMP/f4" 2>&1); rc=$?
elapsed=$(( $(date +%s) - start ))
d1=$(awk '$1 == "round1" { print $2 }' "$TMP/deadlines" | sort -un | head -1)
d2=$(awk '$1 == "round2" { print $2 }' "$TMP/deadlines" | sort -un | tail -1)
expect_eq "deadline covers the whole screen: exit 2" "$rc" 2
expect_has "deadline covers the whole screen: round 2 cut short" "$(row "$out" case-fix)" "pending"
[ -n "$d2" ] && [ "$d2" -lt "${d1:-0}" ] && ok "deadline covers the whole screen: round 2 gets what round 1 left (${d1}s, then ${d2}s)" \
  || nok "deadline covers the whole screen: round 2 gets what round 1 left" "$(cat "$TMP/deadlines")"
[ "$elapsed" -lt 15 ] && ok "deadline covers the whole screen: round 2 stopped, not waited out (${elapsed}s)" \
  || nok "deadline covers the whole screen: round 2 stopped, not waited out (${elapsed}s)"

out=$(MYSPEC_EVAL_MAX_COST_USD=0 "$RUN" --mode screen --base "$BASE" --case case-fix --out "$TMP/f5" 2>&1); rc=$?
expect_eq "no result on either side: exit 2" "$rc" 2
expect_has "no result on either side: still a report" "$out" "no result on either side"

out=$("$RUN" --mode screen --base "$BASE" --case 'no-such-case' --out "$TMP/f6" 2>&1)
expect_has "nothing selected after --case: names the glob" "$out" "--case no-such-case"

echo "# screen.mjs decisions (unit)"
export SCREEN="$SRC_ROOT/scripts/evals/screen.mjs"
verdict() { node --input-type=module -e '
  const { screenCase } = await import(process.env.SCREEN);
  const p = (s) => [...s].map((c) => c === "P");
  const r = screenCase(p(process.argv[2]), p(process.argv[3]), process.argv[4] === "fixed" ? { fixed: true } : {});
  console.log(`${r.next ? "next" : "done"} ${r.verdict}`);' / "$@"; }
expect_eq "0/2 vs 2/2: run a third" "$(verdict FF PP)" "next pending"
expect_eq "0/3 vs 3/3: better" "$(verdict FFF PPP)" "done better"
expect_eq "3/3 vs 0/3: worse" "$(verdict PPP FFF)" "done worse"
expect_eq "1/2 vs 2/2: settled inconclusive" "$(verdict PF PP)" "done inconclusive"
expect_eq "2/2 vs 2/2: settled inconclusive" "$(verdict PP PP)" "done inconclusive"
expect_eq "no runs on a side: no data" "$(verdict '' PP)" "done no-data"
expect_eq "unequal run counts compare on the shorter side" "$(verdict FF PPP)" "next pending"
expect_eq "fixed: 13/15 vs 15/15 differs" "$(verdict PPPPPPPPPPPPPFF PPPPPPPPPPPPPPP fixed)" "done better"
expect_eq "fixed: 14/15 vs 15/15 within noise" "$(verdict PPPPPPPPPPPPPPF PPPPPPPPPPPPPPP fixed)" "done no-clear-gap"

echo
echo "eval-screen: $pass passed, $fail failed"
[ "$fail" = 0 ]
