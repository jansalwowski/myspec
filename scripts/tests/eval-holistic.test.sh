#!/usr/bin/env bash
# Deterministic tests for the holistic judge (#586): scripts/evals/holistic.mjs
# and run.sh's MYSPEC_EVAL_HOLISTIC=1 switch.
#
# No model calls: `claude -p` is a stub (MYSPEC_EVAL_CLAUDE) that passes a
# reply containing GOOD (score 0.9) and fails any other (score 0.2).
#
# Usage: scripts/tests/eval-holistic.test.sh

set -uo pipefail

SRC_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
H="$SRC_ROOT/scripts/evals/holistic.mjs"
TMP=$(cd "$(mktemp -d)" && pwd -P)
trap 'chmod -R u+rwx "$TMP" 2>/dev/null; rm -rf "$TMP"' EXIT

pass=0 fail=0
ok() { pass=$((pass + 1)); echo "ok   $1"; }
nok() { fail=$((fail + 1)); echo "FAIL $1"; [ -n "${2:-}" ] && printf '%s\n' "$2" | sed 's/^/     /'; }
expect_eq() { if [ "$2" = "$3" ]; then ok "$1"; else nok "$1" "expected: [$3]"$'\n'"actual:   [$2]"; fi; }
expect_has() { if grep -qF -- "$3" <<< "$2"; then ok "$1"; else nok "$1" "missing [$3] in:"$'\n'"$2"; fi; }

# ------------------------------------------------------------ stub claude
STUB="$TMP/stub-claude"
cat > "$STUB" <<'SH'
#!/usr/bin/env bash
if [ "${1:-} ${2:-}" = "auth status" ]; then echo '{"loggedIn": true}'; exit 0; fi
if [ "${1:-} ${2:-}" = "plugin eval" ]; then
  # One passing run of the case named by --case, its trace kept as --keep-temp would.
  out="" case_name=""
  while [ $# -gt 0 ]; do
    case "$1" in --output-dir) out="$2"; shift ;; --case) case_name="$2"; shift ;; esac
    shift
  done
  d="$STUB_KEPT/e-run$RANDOM"; mkdir -p "$d/out" "$out"
  printf '{"type":"result","result":"GOOD"}\n' > "$d/out/trace.jsonl"
  gs=$(sed -n 's/^covers:[[:space:]]*\[\(.*\)\][[:space:]]*$/\1/p' "$STUB_EVALS/$case_name/holistic.md" | tr ',' '\n' \
    | sed 's/^ *//; s/ *$//' | sed 's/.*/{"name":"&","passed":true}/' | paste -sd, -)
  printf '{"durationSeconds":1,"partial":false,"suite":{"modelOverride":"sonnet"},"cases":[{"name":"%s","graders":[%s],"arms":{"with":[{"score":1,"costUsd":0.01,"error":null,"tracePath":"%s","graders":[%s]}]}}]}\n' \
    "$case_name" "$gs" "$d/out/trace.jsonl" "$gs" > "$out/aggregate-result.json"
  exit 0
fi
[ "${1:-}" = -p ] || exit 0
[ -n "${STUB_BROKEN:-}" ] && { echo "boom" >&2; exit 1; }   # exits without reading stdin
in=$(cat)
if grep -q GOOD <<< "$in"; then v='{"score":0.9,"pass":true,"reason":"ok"}'; else v='{"score":0.2,"pass":false,"reason":"misses"}'; fi
printf '{"type":"result","total_cost_usd":0.01,"structured_output":%s}\n' "$v"
SH
chmod +x "$STUB"
export MYSPEC_EVAL_CLAUDE="$STUB"

# ------------------------------------------------------------ fixtures
# evals/: case-a opts in (covers g1, g2), case-b does not.
E="$TMP/evals"
mkdir -p "$E/case-a" "$E/case-b"
printf -- '---\ncovers: [g1, g2]\n---\n\nFlag both flaws.\n' > "$E/case-a/holistic.md"

# kept_run <name> <reply>: a directory as --keep-temp leaves it, with a
# read-only part, and its trace path on stdout.
kept_run() {
  local d="$TMP/kept/e-$1"
  mkdir -p "$d/out" "$d/sealed/x"
  printf '{"type":"system","subtype":"init"}\n{"type":"result","subtype":"success","result":"%s"}\n' "$2" > "$d/out/trace.jsonl"
  chmod 000 "$d/sealed"
  echo "$d/out/trace.jsonl"
}
grader() { printf '{"name":"%s","passed":%s}' "$1" "$2"; }

write_results() {
  local R="$1" t1 t2 t3 t4 t5
  t1=$(kept_run a1 "GOOD review") t2=$(kept_run a2 "weak review") t3=$(kept_run a3 "GOOD but errored")
  t4=$(kept_run a4 "GOOD without plugin") t5=$(kept_run b1 "anything")
  mkdir -p "$R/sonnet"
  cat > "$R/sonnet/aggregate-result.json" <<JSON
{"suite":{"modelOverride":"sonnet"},"cases":[
 {"name":"case-a","graders":[{"name":"g1"},{"name":"g2"},{"name":"skill"}],"arms":{
  "with":[
   {"tracePath":"$t1","error":null,"graders":[$(grader g1 true),$(grader g2 true),$(grader skill false)]},
   {"tracePath":"$t2","error":null,"graders":[$(grader g1 true),{"name":"g2","passed":false,"judgeVotes":[true,false,false]}]},
   {"tracePath":"$t3","error":"exit 1: API Error","graders":[$(grader g1 false),$(grader g2 false)]}],
  "without":[
   {"tracePath":"$t4","error":null,"graders":[$(grader g1 false),$(grader g2 true)]}]}},
 {"name":"case-b","arms":{"with":[{"tracePath":"$t5","error":null,"graders":[$(grader g1 true)]}]}}]}
JSON
}

R="$TMP/results"
write_results "$R"

# ------------------------------------------------------------ judge
out=$(node "$H" judge "$R" --evals "$E" 2>&1); rc=$?
expect_eq "judge exits 0" "$rc" "0"
expect_has "judge reports its calls and cost" "$out" "holistic: 3 judge call(s), 0 failed, \$0.03"
HJ="$R/sonnet/holistic.json"
q() { node -e 'const h=JSON.parse(require("fs").readFileSync(process.argv[1],"utf8")); console.log(JSON.stringify(new Function("h", "return " + process.argv[2])(h)))' "$HJ" "$1"; }
expect_eq "the reply is stored" "$(q 'h.cases["case-a"].arms.with[0].reply')" '"GOOD review"'
expect_eq "one judgement per run" "$(q 'h.cases["case-a"].arms.with.map(r=>r.judgements.length)')" '[1,1,0]'
expect_eq "verdict and score from the judge" "$(q '[h.cases["case-a"].arms.with[0].judgements[0].pass, h.cases["case-a"].arms.with[1].judgements[0].score]')" '[true,0.2]'
expect_eq "an errored run is skipped" "$(q 'h.cases["case-a"].arms.with[2].skipped')" '"run ended in an error"'
expect_eq "the without arm is judged too" "$(q 'h.cases["case-a"].arms.without[0].judgements[0].pass')" 'true'
expect_eq "a case with no holistic.md is not judged" "$(q 'h.cases["case-b"] ?? null')" 'null'
expect_eq "every kept run directory is deleted, read-only parts too" "$(ls "$TMP/kept" | wc -l | tr -d ' ')" "0"

# A second judge call judges the stored replies again: no trace needed.
out=$(node "$H" judge "$R" --evals "$E" 2>&1); rc=$?
expect_eq "a second judge exits 0 without traces" "$rc" "0"
expect_eq "a second judge appends a judgement" "$(q 'h.cases["case-a"].arms.with.map(r=>r.judgements.length)')" '[2,2,0]'

# ------------------------------------------------------------ report
printf '{"case-a":{"with":[true,true],"without":[false]}}\n' > "$TMP/labels.json"
out=$(node "$H" report "$R" --evals "$E" --labels "$TMP/labels.json" 2>&1); rc=$?
expect_eq "report exits 0" "$rc" "0"
row_with=$(grep -E '^sonnet +case-a +with ' <<< "$out")
row_without=$(grep -E '^sonnet +case-a +without ' <<< "$out")
# with: run 1 per-req pass, judge pass; run 2 per-req fail, judge fail; run 3 errored (left out).
# Labels say both passed: per-req agrees 1/2, holistic 1/2. g2's votes split on run 2.
expect_eq "with row: runs, per-req, agreement, scores, flips, vote splits" \
  "$(tr -s ' ' <<< "$row_with")" "sonnet case-a with 2 1/2 1/2 0.35 1/2 1/2 0.55 0.49 0/2 1/2"
expect_eq "without row: the judge passes what per-req fails" \
  "$(tr -s ' ' <<< "$row_without")" "sonnet case-a without 1 0/1 1/1 0.00 1/1 0/1 0.90 0.00 0/1 0/1"
expect_eq "a case with no rubric is left out of the report" "$(grep -c case-b <<< "$out")" "0"

printf -- '---\ncovers: [g1, nope]\n---\n\nRubric.\n' > "$E/case-a/holistic.md"
out=$(node "$H" report "$R" --evals "$E" 2>&1); rc=$?
expect_eq "covers naming an unknown grader: exit 2" "$rc" "2"
expect_has "covers naming an unknown grader: says which" "$out" "unknown grader(s): nope"
printf -- '---\ncovers: [g1, g2]\n---\n\nFlag both flaws.\n' > "$E/case-a/holistic.md"

# A failed judge call is recorded and makes judge exit 2.
R2="$TMP/results2"
write_results "$R2"
out=$(STUB_BROKEN=1 node "$H" judge "$R2" --evals "$E" 2>&1); rc=$?
expect_eq "a failed judge call: exit 2" "$rc" "2"
HJ="$R2/sonnet/holistic.json"
expect_has "a failed judge call is recorded" "$(q 'h.cases["case-a"].arms.with[0].judgements[0].error')" "judge call failed"

# A judge that exits before reading a reply larger than the pipe buffer
# (EPIPE) fails that call; judge still writes its results and cleans up.
R3="$TMP/results3"
write_results "$R3"
big=$(head -c 300000 /dev/zero | tr '\0' x)
printf '{"type":"result","result":"%s"}\n' "$big" > "$TMP/kept/e-a1/out/trace.jsonl"
out=$(STUB_BROKEN=1 node "$H" judge "$R3" --evals "$E" 2>&1); rc=$?
expect_eq "a judge that exits on a long reply: exit 2, no crash" "$rc" "2"
expect_has "a judge that exits on a long reply: summary printed" "$out" "holistic: 3 judge call(s), 3 failed"
expect_eq "a judge that exits on a long reply: kept dirs deleted" "$(find "$TMP/kept" -mindepth 1 -maxdepth 1 | wc -l | tr -d ' ')" "0"

# A bad rubric stops judge, and the kept run directories are deleted anyway.
R4="$TMP/results4"
write_results "$R4"
printf -- '---\ncovers:\n  - g1\n---\n\nRubric.\n' > "$E/case-a/holistic.md"
out=$(node "$H" judge "$R4" --evals "$E" 2>&1); rc=$?
expect_eq "a block-list covers: exit 2" "$rc" "2"
expect_has "a block-list covers: names the format" "$out" "covers: [grader, ...]"
expect_eq "a bad rubric still deletes the kept run directories" "$(find "$TMP/kept" -mindepth 1 -maxdepth 1 | wc -l | tr -d ' ')" "0"
printf -- '---\r\ncovers: [g1, g2]\r\n---\r\n\r\nFlag both flaws.\r\n' > "$E/case-a/holistic.md"
out=$(node "$H" report "$R" --evals "$E" 2>&1); rc=$?
expect_eq "a CRLF holistic.md loads" "$rc" "0"
printf -- '---\ncovers: [g1, g2]\n---\n\nFlag both flaws.\n' > "$E/case-a/holistic.md"

# ------------------------------------------------------------ the suite's rubrics
# Every holistic.md in evals/ covers only graders its case has.
for f in "$SRC_ROOT"/evals/*/holistic.md; do
  [ -f "$f" ] || continue
  c=$(basename "$(dirname "$f")")
  missing=""
  for g in $(sed -n 's/^covers:[[:space:]]*\[\(.*\)\][[:space:]]*$/\1/p' "$f" | tr ',' ' '); do
    [ -f "$SRC_ROOT/evals/$c/graders/$g.md" ] || missing="$missing $g"
  done
  expect_eq "$c/holistic.md covers only its own graders" "$missing" ""
done

# ------------------------------------------------------------ run.sh switch
dry() { MYSPEC_EVALS_DRY_RUN=1 "$SRC_ROOT/scripts/evals/run.sh" --mode full --runs 1 --models sonnet --case spec-review-planted-flaws --out "$TMP/dry-$1" 2>&1; }
out=$(MYSPEC_EVAL_HOLISTIC=0 dry off)
if grep -q -- '--keep-temp' <<< "$out"; then nok "run.sh keeps no temp dirs by default"; else ok "run.sh keeps no temp dirs by default"; fi
out=$(MYSPEC_EVAL_HOLISTIC=1 dry on)
expect_has "MYSPEC_EVAL_HOLISTIC=1 keeps each run's temp dir for the judge" "$out" "--keep-temp"

# End to end through run.sh with the stub: the judge runs, and a failed judge
# call only warns (report only), leaving the exit status to the graders.
export STUB_KEPT="$TMP/kept" STUB_EVALS="$SRC_ROOT/evals" MYSPEC_EVAL_PROBE_URL="file:///dev/null"
unset MYSPEC_EVALS_STRICT MYSPEC_EVALS_DRY_RUN MYSPEC_EVAL_THRESHOLD MYSPEC_EVAL_MAX_COST_USD MYSPEC_EVAL_ABLATION
e2e() { MYSPEC_EVAL_HOLISTIC=1 "$SRC_ROOT/scripts/evals/run.sh" --mode full --runs 1 --models sonnet --case spec-review-planted-flaws --out "$TMP/e2e-$1" 2>&1; }
out=$(e2e ok); rc=$?
expect_eq "run.sh holistic mode: exit 0" "$rc" "0"
expect_has "run.sh holistic mode: judges the run" "$out" "holistic: 1 judge call(s), 0 failed"
expect_has "run.sh holistic mode: prints the report" "$out" "spec-review-planted-flaws  with"
expect_eq "run.sh holistic mode: no kept run directory is left" "$(find "$TMP/kept" -mindepth 1 -maxdepth 1 | wc -l | tr -d ' ')" "0"
out=$(STUB_BROKEN=1 e2e broken); rc=$?
expect_eq "run.sh: a failed judge call does not change the exit status" "$rc" "0"
expect_has "run.sh: a failed judge call warns" "$out" "holistic judge: a call failed"

echo
echo "$pass passed, $fail failed"
[ "$fail" = 0 ]
