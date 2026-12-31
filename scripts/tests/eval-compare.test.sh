#!/usr/bin/env bash
# Deterministic tests for the release comparison (scripts/evals/compare.mjs)
# and the baseline/trend files (scripts/evals/baseline.mjs). No model calls.
#
# Fixtures: scripts/tests/fixtures/eval-compare/<set>/<model>/aggregate-result.json
#   worked-old/new  10 paired cases, 3 runs each, plus one case only in each set
#                   and a haiku model only in old. Diffs +.3 +.2 +.2 +.1 +.1 +.1
#                   0 0 -.1 +.2: mean +0.11, sign test +7/-1 (2 ties).
#   passk-old/new   scores barely move but three cases start failing a run:
#                   pass^3 0.90 -> 0.70 while the CI straddles 0 (noise).
#   k5-c3, k5-c1    one case, 5 runs, 3 (resp. 1) passing.
#   stable-old      10 cases passing every run; broken1-new / broken2-new make
#                   1 / 2 of them fail every run.
#   drift-old/new   8 of 10 never-passing cases lose 0.1 each (CI + sign test).
#   drop-old/new    2 of 10 cases fall from 0.9 to 0.2 (per-case score drop).
#   judge-opus      worked-old's haiku results with an opus judge, which is
#                   not a model under test.
#
# Usage: scripts/tests/eval-compare.test.sh

set -uo pipefail

SRC_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
FX="$SRC_ROOT/scripts/tests/fixtures/eval-compare"
CMP="$SRC_ROOT/scripts/evals/compare.mjs"
BASE="$SRC_ROOT/scripts/evals/baseline.mjs"
TMP=$(cd "$(mktemp -d)" && pwd -P)
trap 'rm -rf "$TMP"' EXIT

pass=0 fail=0
ok() { pass=$((pass + 1)); echo "ok   $1"; }
nok() { fail=$((fail + 1)); echo "FAIL $1"; [ -n "${2:-}" ] && printf '%s\n' "$2" | sed 's/^/     /'; }
expect_eq() { if [ "$2" = "$3" ]; then ok "$1"; else nok "$1" "expected: [$3]"$'\n'"actual:   [$2]"; fi; }
expect_has() { if grep -qF -- "$3" <<< "$2"; then ok "$1"; else nok "$1" "missing [$3] in:"$'\n'"$2"; fi; }

# jf <file> <js expression over `d`>: print a value from a JSON file.
jf() { node -e 'const d = JSON.parse(require("fs").readFileSync(process.argv[1], "utf8")); const v = eval(process.argv[2]); console.log(typeof v === "object" ? JSON.stringify(v) : v)' "$1" "$2"; }

cmp_json() {  # cmp_json <name> <old> <new> [args...]: writes $TMP/<name>.json, sets RC
  local name="$1"; shift
  node "$CMP" "$@" --json > "$TMP/$name.json" 2> "$TMP/$name.err"
  RC=$?
}

echo "# worked example (improved)"
cmp_json worked "$FX/worked-old" "$FX/worked-new"
W="$TMP/worked.json"
expect_eq "exit 0 when not regressed" "$RC" 0
expect_eq "verdict improved" "$(jf "$W" d.verdict)" improved
expect_eq "paired cases exclude one-sided cases" "$(jf "$W" d.models.sonnet.n_paired)" 10
expect_eq "mean paired delta" "$(jf "$W" d.models.sonnet.mean_delta)" 0.11
expect_eq "bootstrap 95% CI, seed 42, 10000 resamples" "$(jf "$W" d.models.sonnet.ci)" "[0.04,0.18]"
expect_eq "sign test counts and exact p = 2*(1+8)/256" "$(jf "$W" d.models.sonnet.sign)" '{"pos":7,"neg":1,"ties":2,"p":0.0703}'
expect_eq "per-case diff" "$(jf "$W" 'd.models.sonnet.cases.map(c => c.name + "=" + c.diff).join(" ")')" \
  "case-01=0.3 case-02=0.2 case-03=0.2 case-04=0.1 case-05=0.1 case-06=0.1 case-07=0 case-08=0 case-09=-0.1 case-10=0.2"
expect_eq "per-case old/new means" "$(jf "$W" '[d.models.sonnet.cases[5].old_mean, d.models.sonnet.cases[5].new_mean]')" "[0.9,1]"
expect_eq "k defaults to the run count" "$(jf "$W" d.models.sonnet.k)" 3
expect_eq "pass@3 old/new" "$(jf "$W" '[d.models.sonnet.old.pass_at_k, d.models.sonnet.new.pass_at_k]')" "[0.4,0.5]"
expect_eq "pass^3 old/new" "$(jf "$W" '[d.models.sonnet.old.pass_hat_k, d.models.sonnet.new.pass_hat_k]')" "[0.3,0.3]"
expect_eq "flaky cases, old" "$(jf "$W" d.models.sonnet.old.flaky)" '["case-06"]'
expect_eq "flaky cases, new" "$(jf "$W" d.models.sonnet.new.flaky)" '["case-09","case-10"]'
expect_eq "case only in old is reported" "$(jf "$W" d.models.sonnet.only_old)" '["gone"]'
expect_eq "case only in new is reported" "$(jf "$W" d.models.sonnet.only_new)" '["added"]'
expect_eq "model only in old is reported, not compared" "$(jf "$W" '[d.only_old_models, Object.keys(d.models)]')" '[["haiku"],["sonnet"]]'

node "$CMP" "$FX/worked-old" "$FX/worked-new" > "$TMP/worked.txt"
TXT=$(cat "$TMP/worked.txt")
expect_has "text: summary line" "$TXT" "paired cases 10 · mean delta +0.110  95% CI [+0.040, +0.180] · sign test +7/-1 (2 ties) p=0.0703"
expect_has "text: case row with run pattern" "$TXT" "case-06  0.90  1.00  +0.10  PFP       PPP"
expect_has "text: excluded cases" "$TXT" "only in old (excluded): gone"
expect_has "text: verdict" "$TXT" "Verdict: improved"

node "$CMP" "$FX/worked-old" "$FX/worked-new" --json > "$TMP/worked2.json"
expect_eq "deterministic: a second run is byte-identical" "$(cmp -s "$W" "$TMP/worked2.json" && echo same)" same

# Independent check of the seeded bootstrap: a Python port of mulberry32 and
# the percentile rule must land on the same CI.
if command -v python3 >/dev/null 2>&1; then
  PY_CI=$(python3 - "$FX/worked-old/sonnet/aggregate-result.json" "$FX/worked-new/sonnet/aggregate-result.json" <<'PY'
import json, math, sys
def means(p):
    d = json.load(open(p))
    out = {}
    for c in d["cases"]:
        s = [math.floor(r["score"] * 1e4 + 0.5) / 1e4 for r in c["arms"]["with"]]
        t = 0.0
        for x in s: t += x
        out[c["name"]] = t / len(s)
    return out
o, n = means(sys.argv[1]), means(sys.argv[2])
diffs = [n[k] - o[k] for k in sorted(o) if k in n]
M = 0xFFFFFFFF
def imul(a, b): return (a * b) & M
a = 42
def rng():
    global a
    a = (a + 0x6D2B79F5) & M
    t = imul(a ^ (a >> 15), 1 | a)
    t = ((t + imul(t ^ (t >> 7), 61 | t)) & M) ^ t
    return ((t ^ (t >> 14)) & M) / 4294967296
B, k = 10000, len(diffs)
ms = []
for _ in range(B):
    s = 0.0
    for _ in range(k): s += diffs[math.floor(rng() * k)]
    ms.append(s / k)
ms.sort()
r4 = lambda x: math.floor(x * 1e4 + 0.5) / 1e4
lo, hi = r4(ms[math.floor(0.025 * B)]), r4(ms[math.ceil(0.975 * B) - 1])
fmt = lambda x: ("%g" % x)
print("[%s,%s]" % (fmt(lo), fmt(hi)))
PY
)
  expect_eq "bootstrap CI matches an independent Python implementation" "$PY_CI" "[0.04,0.18]"
else
  echo "skip bootstrap cross-check (python3 not found)"
fi

echo "# verdict branches"
cmp_json broken2 "$FX/stable-old" "$FX/broken2-new"
expect_eq "2 stable cases now failing every run: regressed, exit 1" "$RC $(jf "$TMP/broken2.json" d.verdict)" "1 regressed"
expect_eq "the regressed cases are named" "$(jf "$TMP/broken2.json" d.models.sonnet.regressed_cases)" '["case-01","case-02"]'
expect_eq "per-case flag says what changed" "$(jf "$TMP/broken2.json" d.models.sonnet.cases[0].flag)" "was PPP, now FFF"
expect_eq "CI upper bound exactly 0 (the rest tied) is not 'below 0'" \
  "$(jf "$TMP/broken2.json" '[d.models.sonnet.ci[1], d.models.sonnet.reasons.length, d.models.sonnet.reasons[0].startsWith("2 case(s) regressed")]')" '[0,1,true]'

cmp_json broken1 "$FX/stable-old" "$FX/broken1-new"
expect_eq "1 regressed case: no-change with a warning, exit 0" \
  "$RC $(jf "$TMP/broken1.json" '[d.verdict, d.models.sonnet.warnings.length]')" '0 ["no-change",1]'

cmp_json passk "$FX/passk-old" "$FX/passk-new"
expect_eq "3 cases each losing 1 of 3 runs is noise: no-change, exit 0" \
  "$RC $(jf "$TMP/passk.json" '[d.verdict, d.models.sonnet.old.pass_hat_k, d.models.sonnet.new.pass_hat_k]')" '0 ["no-change",0.9,0.7]'
expect_eq "sign test p with 1 up, 3 down" "$(jf "$TMP/passk.json" d.models.sonnet.sign.p)" 0.625

cmp_json drift "$FX/drift-old" "$FX/drift-new"
expect_eq "broad drift: CI below 0 and sign test p <= 0.05: regressed" \
  "$RC $(jf "$TMP/drift.json" '[d.verdict, d.models.sonnet.ci[1] < 0, d.models.sonnet.sign.p, d.models.sonnet.regressed_cases]')" '1 ["regressed",true,0.0078,[]]'
expect_has "reason names the CI and the sign test" "$(jf "$TMP/drift.json" 'd.models.sonnet.reasons[0]')" "lies entirely below 0 and the sign test agrees"
cmp_json drift-strict "$FX/drift-old" "$FX/drift-new" --sign-alpha 0.005
expect_eq "CI below 0 but the sign test not significant: no-change" "$RC $(jf "$TMP/drift-strict.json" d.verdict)" "0 no-change"

cmp_json reversed "$FX/worked-new" "$FX/worked-old"
expect_eq "CI below 0 with sign p 0.07 and no regressed case: no-change" \
  "$RC $(jf "$TMP/reversed.json" '[d.verdict, d.models.sonnet.ci]')" '0 ["no-change",[-0.18,-0.04]]'

cmp_json drop "$FX/drop-old" "$FX/drop-new"
expect_eq "mean score falling by >= 0.67 in 2 cases: regressed" \
  "$RC $(jf "$TMP/drop.json" '[d.verdict, d.models.sonnet.regressed_cases, d.models.sonnet.cases[0].flag]')" '1 ["regressed",["case-01","case-02"],"mean score 0.90 -> 0.20"]'

cmp_json same "$FX/worked-new" "$FX/worked-new"
expect_eq "identical sets: no-change, CI [0,0], p=1" \
  "$RC $(jf "$TMP/same.json" '[d.verdict, d.models.sonnet.ci, d.models.sonnet.sign.p]')" '0 ["no-change",[0,0],1]'

cmp_json single "$FX/k5-c3" "$FX/k5-c1"
expect_eq "1 paired case: insufficient-data, exit 0, however it moved" \
  "$RC $(jf "$TMP/single.json" '[d.verdict, d.models.sonnet.verdict]')" '0 ["insufficient-data","insufficient-data"]'
cmp_json four "$FX/stable-old" "$FX/broken2-new" --case 'case-0[1-4]'
expect_eq "4 paired cases, 2 broken: still insufficient-data (minimum 5)" "$RC $(jf "$TMP/four.json" d.verdict)" "0 insufficient-data"

echo "# adaptive runs: a single passing baseline run counts as stable"
ADAPT=$(COMPARE="$SRC_ROOT/scripts/evals/compare.mjs" node --input-type=module -e '
  const { DEFAULTS, compareModel } = await import(process.env.COMPARE);
  const P = { scores: [1], passed: [true] }, F3 = { scores: [0.5, 0.5, 0.5], passed: [false, false, false] };
  const cases = (broken) => Object.fromEntries(Array.from({ length: 6 }, (_, i) => [`c${i}`, i < broken ? F3 : P]));
  const two = compareModel({ cases: cases(0) }, { cases: cases(2) }, DEFAULTS);
  const one = compareModel({ cases: cases(0) }, { cases: cases(1) }, DEFAULTS);
  const old = compareModel({ cases: cases(0) }, { cases: cases(2) }, { ...DEFAULTS, minStableRuns: 2 });
  console.log([two.verdict, two.regressed_cases.length, one.verdict, old.verdict].join(" "));
')
expect_eq "1-run P baseline, 2 cases now FFF: regressed; 1 case: warning only; old 2-run minimum missed it" "$ADAPT" "regressed 2 no-change no-change"

echo "# calibration (Monte Carlo, seeded; RELEASING.md records the numbers)"
CAL=$(node "$SRC_ROOT/scripts/evals/calibrate.mjs" --trials 1000 --json)
echo "     $CAL"
# Adaptive runs must catch two broken cases at least as often as 3 fixed runs (80%).
BOUNDS=("sonnet A/A <= 5" "sonnet-flaky3 A/A <= 5" "haiku A/A <= 5" "haiku-low A/A <= 5"
        "adaptive sonnet A/A <= 5" "adaptive sonnet-flaky3 A/A <= 5" "adaptive sonnet-flaky5 A/A <= 5" "first adaptive sonnet A/A <= 5"
        "sonnet break 2 >= 80" "sonnet break 3 >= 95" "haiku break 2 >= 25" "haiku break 3 >= 40"
        "adaptive sonnet break 2 >= 80" "adaptive sonnet break 3 >= 95" "first adaptive break 2 >= 80")
# One line per bound: "yes <pct>" or "no <pct>".
HELD=$(node -e '
  const [cal, ...bounds] = process.argv.slice(1);
  const d = JSON.parse(cal);
  for (const b of bounds) {
    const [, name, op, limit] = b.match(/^(.*) (<=|>=) (\d+)$/);
    console.log((op === "<=" ? d[name] <= Number(limit) : d[name] >= Number(limit)) ? "yes" : "no", d[name]);
  }' "$CAL" "${BOUNDS[@]}")
for b in "${BOUNDS[@]}"; do
  IFS=' ' read -r held pct || held=missing pct="no result"
  case "$b" in *'<='*) what="A/A false alarms" ;; *) what="detection rate" ;; esac
  if [ "$held" = yes ]; then ok "$what, $b% ($pct%)"; else nok "$what, $b%" "$pct%"; fi
done <<< "$HELD"

echo "# pass@k and pass^k estimators"
cmp_json k5c3 "$FX/k5-c3" "$FX/k5-c3" --k 3
expect_eq "n=5 c=3 k=3: pass@3 = 1, pass^3 = C(3,3)/C(5,3) = 0.1" \
  "$(jf "$TMP/k5c3.json" '[d.models.sonnet.old.pass_at_k, d.models.sonnet.old.pass_hat_k]')" "[1,0.1]"
cmp_json k5c3d "$FX/k5-c3" "$FX/k5-c3"
expect_eq "n=5 c=3, default k=5: pass@5 = 1, pass^5 = 0" \
  "$(jf "$TMP/k5c3d.json" '[d.models.sonnet.k, d.models.sonnet.old.pass_at_k, d.models.sonnet.old.pass_hat_k]')" "[5,1,0]"
cmp_json k5c1 "$FX/k5-c1" "$FX/k5-c1" --k 3
expect_eq "n=5 c=1 k=3: pass@3 = 1 - C(4,3)/C(5,3) = 0.6, pass^3 = 0" \
  "$(jf "$TMP/k5c1.json" '[d.models.sonnet.old.pass_at_k, d.models.sonnet.old.pass_hat_k]')" "[0.6,0]"
expect_eq "flaky: mixed pass/fail across 5 runs" "$(jf "$TMP/k5c1.json" d.models.sonnet.old.flaky)" '["five-runs"]'

echo "# bad input"
cmp_json bigk "$FX/worked-old" "$FX/worked-new" --k 4
expect_eq "--k above the run count: exit 2" "$RC" 2
expect_has "--k error names the run count" "$(cat "$TMP/bigk.err")" "only 3 run(s)"
cmp_json nocommon "$FX/k5-c3" "$FX/worked-new"
expect_eq "no case in common: exit 2" "$RC" 2
cmp_json missing "$TMP/nope" "$FX/worked-new"
expect_eq "missing set: exit 2" "$RC" 2
cmp_json glob "$FX/worked-old" "$FX/worked-new" --case 'case-0[!1-7]'
expect_eq "--case takes a shell glob with brackets" "$(jf "$TMP/glob.json" 'd.models.sonnet.cases.map(c => c.name)')" '["case-08","case-09"]'
cmp_json glob2 "$FX/worked-old" "$FX/worked-new" --case 'case-0?'
expect_eq "--case filters both sets before pairing" "$(jf "$TMP/glob2.json" '[d.models.sonnet.n_paired, d.models.sonnet.only_old.length]')" "[9,0]"
cmp_json glob3 "$FX/worked-old" "$FX/worked-new" --case 'zzz*'
expect_eq "--case matching nothing: exit 2" "$RC" 2

echo "# baseline files"
EV="$TMP/evals"
mkdir -p "$EV/_fixtures" "$EV/results/old"
echo "lib" > "$EV/_fixtures/lib.sh"
for c in case-01 case-02 case-03 case-04 case-05 case-06 case-07 case-08 case-09 case-10 gone added; do
  mkdir -p "$EV/$c" && echo "prompt $c" > "$EV/$c/prompt.md"
done
node "$BASE" write "$FX/worked-old" --out "$TMP/q/baselines/v1.0.0.json" --version 1.0.0 --commit abc \
  --evals-dir "$EV" --model-id sonnet=claude-sonnet-x --model-id haiku=claude-haiku-y
B1="$TMP/q/baselines/v1.0.0.json"
expect_eq "baseline records version, tag, source, Claude Code, runs" \
  "$(jf "$B1" '[d.version, d.tag, d.source, d.claude_code, d.runs, d.judge_model]')" '["1.0.0","v1.0.0","release","2.1.284",3,"sonnet"]'
expect_eq "baseline records the resolved model ids" "$(jf "$B1" '[d.models.sonnet.model_id, d.models.haiku.model_id]')" '["claude-sonnet-x","claude-haiku-y"]'
expect_eq "baseline records per-case run scores and passes" "$(jf "$B1" 'd.models.sonnet.cases["case-06"]')" \
  '{"scores":[1,0.7,1],"passed":[true,false,true],"cost_usd":0.33,"duration_s":30}'
expect_eq "baseline records model cost and duration" "$(jf "$B1" '[d.models.sonnet.cost_usd, d.models.sonnet.duration_s]')" "[3.63,60]"
expect_eq "one line per case (11 sonnet + 1 haiku)" "$(grep -c '": {"scores"' "$B1")" 12
expect_eq "baseline hashes the cases it ran and _fixtures/" \
  "$(jf "$B1" '[Object.keys(d.evals.cases).length, "added" in d.evals.cases, /^[0-9a-f]{16}$/.test(d.evals.fixtures)]')" '[11,false,true]'

node "$BASE" write "$FX/worked-old" --out "$TMP/noid.json" --version 1.0.0 --evals-dir "$EV" --model-id 'sonnet=!probe failed: offline'
expect_eq "an unresolved model id is stored with its reason, never as null" \
  "$(jf "$TMP/noid.json" '["model_id" in d.models.sonnet, d.models.sonnet.model_id_unresolved, d.models.haiku.model_id_unresolved]')" \
  '[false,"probe failed: offline","no --model-id given"]'

node "$CMP" "$B1" "$FX/worked-new" --json > "$TMP/from-baseline.json"
expect_eq "a stored baseline compares exactly like the raw results" \
  "$(jf "$TMP/from-baseline.json" 'JSON.stringify(d.models)')" "$(jf "$W" 'JSON.stringify(d.models)')"

hw() { node "$BASE" write "$1" --out "$2" --version 1.1.0 --evals-dir "$EV" "${@:3}"; }
hw "$FX/worked-new" "$TMP/head.json" --model-id sonnet=claude-sonnet-x
hw "$FX/passk-new" "$TMP/head-patch.json" --model-id sonnet=claude-sonnet-x
hw "$FX/worked-new" "$TMP/head-newid.json" --model-id sonnet=claude-sonnet-z
hw "$FX/worked-new" "$TMP/head-noid.json" --model-id 'sonnet=!probe failed: offline'
sed 's/"claude_code": "2.1.284"/"claude_code": "2.2.0"/' "$TMP/head.json" > "$TMP/head-minor.json"
chk() { node "$BASE" check "$1" "$2" --evals-dir "$EV" "${@:3}"; }

echo "# reuse or rerun"
expect_eq "matching baseline: reuse, only the case missing from it re-runs" \
  "$(chk "$B1" "$TMP/head.json" --models sonnet | cut -d' ' -f1,2 | tr '\n' '|')" "REUSE sonnet|RERUN-CASE added|"
expect_has "patch-level Claude Code change: rerun by default" "$(chk "$B1" "$TMP/head-patch.json" --models sonnet)" \
  "RERUN sonnet Claude Code 2.1.284 -> 2.1.290"
expect_eq "--cc-match minor: a patch change reuses" "$(chk "$B1" "$TMP/head-patch.json" --models sonnet --cc-match minor | head -1 | cut -d' ' -f1,2)" "REUSE sonnet"
expect_has "--cc-match minor: a minor change reruns" "$(chk "$B1" "$TMP/head-minor.json" --models sonnet --cc-match minor)" \
  "RERUN sonnet Claude Code 2.1.284 -> 2.2.0 (major.minor changed)"
expect_has "resolved model id changed: rerun" "$(chk "$B1" "$TMP/head-newid.json" --models sonnet)" \
  "RERUN sonnet resolved model claude-sonnet-x -> claude-sonnet-z"
expect_has "model id not resolved now: rerun, with the reason" "$(chk "$B1" "$TMP/head-noid.json" --models sonnet)" \
  "RERUN sonnet model id not resolved now (probe failed: offline)"
expect_has "model id not resolved in the baseline: rerun" "$(chk "$TMP/noid.json" "$TMP/head.json" --models sonnet)" \
  "RERUN sonnet baseline model id was not resolved (probe failed: offline)"
expect_has "no baseline file: rerun" "$(chk "$TMP/q/baselines/v0.9.0.json" "$TMP/head.json" --models sonnet)" \
  "RERUN sonnet no stored baseline (v0.9.0.json)"
node "$BASE" write "$FX/k5-c3" --out "$TMP/sonnet-only.json" --version 1.0.0 --evals-dir "$EV" --model-id sonnet=claude-sonnet-x
expect_has "model missing from the baseline: rerun that model only" \
  "$(chk "$TMP/sonnet-only.json" "$B1" --models sonnet,haiku)" "RERUN haiku baseline has no haiku results"

echo "# tool grants (#723)"
printf '# a comment\nWrite\nBash(git diff:*)\n' > "$EV/grants.txt"
node "$BASE" write "$FX/worked-old" --out "$TMP/g1.json" --version 1.0.0 --evals-dir "$EV" --model-id sonnet=claude-sonnet-x --model-id haiku=claude-haiku-y
expect_eq "baseline hashes evals/grants.txt" "$(jf "$TMP/g1.json" '/^[0-9a-f]{16}$/.test(d.evals.grants)')" "true"
printf '# another comment\n\nWrite\n  Bash(git diff:*)  \n' > "$EV/grants.txt"
expect_eq "a comment or blank-line change to the grants: reuse" "$(chk "$TMP/g1.json" "$TMP/head.json" --models sonnet | head -1 | cut -d' ' -f1,2)" "REUSE sonnet"
printf 'Write\nBash(git diff:*)\nBash(git log:*)\n' > "$EV/grants.txt"
expect_eq "a grant change: every model re-runs" "$(chk "$TMP/g1.json" "$TMP/head.json" --models sonnet,haiku | tr '\n' '|')" \
  "RERUN sonnet evals/grants.txt changed since the baseline|RERUN haiku evals/grants.txt changed since the baseline|"
expect_eq "a baseline with no grants hash, grants now: every model re-runs" "$(chk "$B1" "$TMP/head.json" --models sonnet | tr '\n' '|')" \
  "RERUN sonnet baseline has no evals/grants.txt hash|"
# A merge that keeps stored results keeps their grants hash, so the next
# check re-runs them (code review of #723).
node "$BASE" write "$FX/worked-old" --out "$TMP/g2.json" --version 1.0.0 --evals-dir "$EV" --model-id sonnet=claude-sonnet-x --model-id haiku=claude-haiku-y
node "$BASE" write "$FX/k5-c3" --out "$TMP/gm1.json" --version 1.0.0 --source rerun --evals-dir "$EV" --merge-into "$TMP/g1.json" --replace-models sonnet
expect_eq "merge keeping results from other grants: the stored grants hash stays" "$(jf "$TMP/gm1.json" d.evals.grants)" "$(jf "$TMP/g1.json" d.evals.grants)"
node "$BASE" write "$FX/worked-old" --out "$TMP/gm2.json" --version 1.0.0 --source rerun --evals-dir "$EV" --merge-into "$TMP/g1.json" --replace-models sonnet,haiku
expect_eq "merge replacing every stored model: the current grants hash" "$(jf "$TMP/gm2.json" d.evals.grants)" "$(jf "$TMP/g2.json" d.evals.grants)"
# The with/without lift ran with the grants too: a grant change measures it again.
withlift() {  # withlift <in> <out> <grants hash>
  node -e 'const fs=require("fs");const d=JSON.parse(fs.readFileSync(process.argv[1],"utf8"));d.lift={sonnet:{model_id:"claude-sonnet-x",measured_on:"1.0.0",tags:["lift"],runs:null,inputs:{},grants:process.argv[3],cases:{}}};fs.writeFileSync(process.argv[2],JSON.stringify(d))' "$1" "$2" "$3"
}
withlift "$TMP/g1.json" "$TMP/gl-old.json" "$(jf "$TMP/g1.json" d.evals.grants)"
withlift "$TMP/g1.json" "$TMP/gl-new.json" "$(jf "$TMP/g2.json" d.evals.grants)"
lc() { node "$BASE" lift-check "$1" "$TMP/head.json" --models sonnet --evals-dir "$EV" --tags lift; }
expect_eq "lift-check: same grants: carry" "$(lc "$TMP/gl-new.json" | cut -d' ' -f1,2)" "CARRY sonnet"
expect_eq "lift-check: the grants changed: measure again" "$(lc "$TMP/gl-old.json")" "RUN sonnet evals/grants.txt changed since v1.0.0"
rm "$EV/grants.txt"

echo "# plugin location (#713)"
expect_eq "location: Claude Code's temp dir" "$(node "$BASE" location /private/tmp/claude-502/x/myspec-eval-plugin.AB)" claude-tmp
expect_eq "location: /tmp/claude-<uid> on Linux" "$(node "$BASE" location /tmp/claude-1000)" claude-tmp
expect_eq "location: the system temp dir" "$(node "$BASE" location /var/folders/ab/T/myspec-eval-plugin.AB)" other
expect_eq "location: a lookalike name" "$(node "$BASE" location /tmp/claude-code-cache/x)" other
node "$BASE" write "$FX/worked-old" --out "$TMP/loc-o.json" --version 1.0.0 --evals-dir "$EV" --model-id sonnet=claude-sonnet-x --model-id haiku=claude-haiku-y --plugin-location other
hw "$FX/worked-new" "$TMP/head-loc-o.json" --model-id sonnet=claude-sonnet-x --plugin-location other
hw "$FX/worked-new" "$TMP/head-loc-c.json" --model-id sonnet=claude-sonnet-x --plugin-location claude-tmp
expect_eq "baseline records the plugin location" "$(jf "$TMP/loc-o.json" d.plugin_location)" other
expect_eq "same location: reuse" "$(chk "$TMP/loc-o.json" "$TMP/head-loc-o.json" --models sonnet | head -1 | cut -d' ' -f1,2)" "REUSE sonnet"
expect_eq "a different location: every model re-runs" "$(chk "$TMP/loc-o.json" "$TMP/head-loc-c.json" --models sonnet,haiku | tr '\n' '|')" \
  "RERUN sonnet plugin loaded from claude-tmp, baseline from other (#713)|RERUN haiku plugin loaded from claude-tmp, baseline from other (#713)|"
expect_eq "a baseline from before the field: reuse" "$(chk "$B1" "$TMP/head-loc-c.json" --models sonnet | head -1 | cut -d' ' -f1,2)" "REUSE sonnet"
node "$BASE" write "$FX/k5-c3" --out "$TMP/locm1.json" --version 1.0.0 --source rerun --evals-dir "$EV" --merge-into "$TMP/loc-o.json" --replace-models sonnet --plugin-location claude-tmp
expect_eq "merge keeping results from another location: mixed" "$(jf "$TMP/locm1.json" d.plugin_location)" mixed
expect_eq "and the next check re-runs every model, even from the re-run's location" "$(chk "$TMP/locm1.json" "$TMP/head-loc-c.json" --models sonnet)" \
  "RERUN sonnet plugin loaded from claude-tmp, baseline from mixed (#713)"
node "$BASE" write "$FX/k5-c3" --out "$TMP/locm3.json" --version 1.0.0 --source rerun --evals-dir "$EV" --merge-into "$TMP/loc-o.json" --replace-models sonnet --plugin-location other
expect_eq "merge keeping results from the same location: that location" "$(jf "$TMP/locm3.json" d.plugin_location)" other
node "$BASE" write "$FX/worked-old" --out "$TMP/locm2.json" --version 1.0.0 --source rerun --evals-dir "$EV" --merge-into "$TMP/loc-o.json" --replace-models sonnet,haiku --plugin-location claude-tmp
expect_eq "merge replacing every stored model: the current location" "$(jf "$TMP/locm2.json" d.plugin_location)" claude-tmp
expect_eq "an unknown location value is refused" "$(node "$BASE" write "$FX/worked-old" --out "$TMP/locx.json" --version 1.0.0 --evals-dir "$EV" --plugin-location elsewhere >/dev/null 2>&1; echo $?)" 2

echo "# judge model"
expect_eq "baseline records the judge's resolved id from the --model-id of its alias" "$(jf "$B1" d.judge_model_id)" claude-sonnet-x
node "$BASE" write "$FX/judge-opus" --out "$TMP/jo-noid.json" --version 1.0.0 --evals-dir "$EV" --model-id haiku=claude-haiku-y
expect_eq "judge alias with no --model-id: stored unresolved with the reason" \
  "$(jf "$TMP/jo-noid.json" '["judge_model_id" in d, d.judge_model_id_unresolved]')" '[false,"no --model-id given for opus"]'
node "$BASE" write "$FX/judge-opus" --out "$TMP/jo.json" --version 1.0.0 --evals-dir "$EV" \
  --model-id haiku=claude-haiku-y --model-id opus=claude-opus-w
expect_eq "a judge alias that is not a model under test: resolved id stored, no opus model added" \
  "$(jf "$TMP/jo.json" '[d.judge_model, d.judge_model_id, Object.keys(d.models).join()]')" '["opus","claude-opus-w","haiku"]'
hw "$FX/worked-old" "$TMP/head-judge.json" --model-id sonnet=claude-sonnet-z --model-id haiku=claude-haiku-y
expect_eq "judge's resolved id changed: a model whose own id held re-runs too" \
  "$(chk "$B1" "$TMP/head-judge.json" --models sonnet,haiku | tr '\n' '|')" \
  "RERUN sonnet resolved model claude-sonnet-x -> claude-sonnet-z|RERUN haiku judge sonnet resolved claude-sonnet-x -> claude-sonnet-z|"
hw "$FX/worked-old" "$TMP/head-judge-noid.json" --model-id 'sonnet=!probe failed: offline' --model-id haiku=claude-haiku-y
expect_has "judge id not resolved now: rerun, with the reason" "$(chk "$B1" "$TMP/head-judge-noid.json" --models haiku)" \
  "RERUN haiku judge sonnet model id not resolved now (probe failed: offline)"
node "$BASE" write "$FX/worked-old" --out "$TMP/judge-noid-base.json" --version 1.0.0 --evals-dir "$EV" \
  --model-id 'sonnet=!probe failed: offline' --model-id haiku=claude-haiku-y
expect_has "judge id not resolved in the baseline: rerun" "$(chk "$TMP/judge-noid-base.json" "$TMP/head-judge.json" --models haiku)" \
  "RERUN haiku baseline judge sonnet model id was not resolved (probe failed: offline)"
grep -v '"judge_model_id' "$B1" > "$TMP/legacy.json"
expect_eq "a baseline from before judge ids (no field at all): reused, with a note, no rerun storm" \
  "$(chk "$TMP/legacy.json" "$TMP/head-judge.json" --models haiku | head -1)" \
  "REUSE haiku Claude Code 2.1.284; model claude-haiku-y; judge id not recorded in the baseline"
expect_has "a baseline from before judge ids still re-runs when the judge alias changed" \
  "$(chk "$TMP/legacy.json" "$TMP/jo.json" --models haiku)" "RERUN haiku judge sonnet -> opus"
mkdir -p "$TMP/nojudge/haiku"
grep -v '"judgeModel"' "$FX/worked-old/haiku/aggregate-result.json" > "$TMP/nojudge/haiku/aggregate-result.json"
hw "$TMP/nojudge" "$TMP/head-nojudge.json" --model-id haiku=claude-haiku-y
expect_has "results with no judge after a judged baseline: rerun, naming the change" \
  "$(chk "$B1" "$TMP/head-nojudge.json" --models haiku)" "RERUN haiku judge sonnet -> none"
expect_eq "no judge on either side: reused, no judge note" \
  "$(chk "$TMP/head-nojudge.json" "$TMP/head-nojudge.json" --models haiku | head -1)" "REUSE haiku Claude Code 2.1.284; model claude-haiku-y"
node "$BASE" write "$FX/k5-c3" --out "$TMP/merge-legacy.json" --version 1.0.0 --evals-dir "$EV" \
  --model-id sonnet=claude-sonnet-z --merge-into "$TMP/legacy.json" --replace-models ''
expect_eq "a merge that keeps stored results keeps the stored judge fields (none, for an old baseline)" \
  "$(jf "$TMP/merge-legacy.json" '["judge_model_id" in d, "judge_model_id_unresolved" in d, d.judge_model]')" '[false,false,"sonnet"]'
node "$BASE" write "$FX/worked-old" --out "$TMP/merge-all.json" --version 1.0.0 --evals-dir "$EV" \
  --model-id sonnet=claude-sonnet-z --model-id haiku=claude-haiku-y --merge-into "$TMP/legacy.json" --replace-models sonnet,haiku
expect_eq "a merge that replaces every stored model records today's judge id" "$(jf "$TMP/merge-all.json" d.judge_model_id)" claude-sonnet-z

echo "prompt case-03, reworded" > "$EV/case-03/prompt.md"
expect_eq "a changed case directory re-runs that case" \
  "$(chk "$B1" "$TMP/head.json" --models sonnet | grep RERUN-CASE | tr '\n' '|')" \
  "RERUN-CASE added not in the baseline|RERUN-CASE case-03 evals/case-03/ changed since the baseline (project instructions aside)|"
expect_eq "--case limits the case reruns" "$(chk "$B1" "$TMP/head.json" --models sonnet --case 'case-0*' | grep -c RERUN-CASE)" 1
# A manual case (#714) runs only when --case names it, so HEAD has no result
# for it and the previous tag must not pay for one either.
printf -- '---\ntags: [skill:x, manual]\n---\n\nprompt case-03, manual\n' > "$EV/case-03/prompt.md"
expect_eq "a changed manual case is not re-run" \
  "$(chk "$B1" "$TMP/head.json" --models sonnet | grep RERUN-CASE | tr '\n' '|')" "RERUN-CASE added not in the baseline|"
expect_eq "a changed manual case is re-run when --case names it" \
  "$(chk "$B1" "$TMP/head.json" --models sonnet --case case-03 | cut -d' ' -f1,2)" "REUSE sonnet
RERUN-CASE case-03"
echo "prompt case-03, reworded" > "$EV/case-03/prompt.md"
# A case HEAD did not run (an on-change case left out, #715) has nothing to
# pair with, so the previous tag does not run it either.
node -e 'const fs = require("fs"); const d = JSON.parse(fs.readFileSync(process.argv[1], "utf8"));
  for (const m of Object.values(d.models)) delete m.cases.added;
  fs.writeFileSync(process.argv[2], JSON.stringify(d));' "$TMP/head.json" "$TMP/head-noadded.json"
expect_eq "a case HEAD has no result for is not re-run" \
  "$(chk "$B1" "$TMP/head-noadded.json" --models sonnet | grep RERUN-CASE | tr '\n' '|')" \
  "RERUN-CASE case-03 evals/case-03/ changed since the baseline (project instructions aside)|"
# A merged baseline can keep a case's hash but no result for a model whose
# re-run skipped it (an unchanged on-change case, #715 review).
node -e 'const fs = require("fs"); const d = JSON.parse(fs.readFileSync(process.argv[1], "utf8"));
  delete d.models.sonnet.cases["case-02"];
  fs.writeFileSync(process.argv[2], JSON.stringify(d));' "$B1" "$TMP/b1-no02.json"
expect_eq "a stored hash without the model's result re-runs the case" \
  "$(chk "$TMP/b1-no02.json" "$TMP/head.json" --models sonnet | grep 'RERUN-CASE case-02')" \
  "RERUN-CASE case-02 the baseline has no sonnet result for it"
echo "lib v2" > "$EV/_fixtures/lib.sh"
expect_eq "a _fixtures/ change re-runs everything when the baseline has no workspace hashes" "$(chk "$B1" "$TMP/head.json" --models sonnet,haiku | tr '\n' '|')" \
  "RERUN sonnet evals/_fixtures/ changed since the baseline, which has no workspace hashes|RERUN haiku evals/_fixtures/ changed since the baseline, which has no workspace hashes|"
echo "results are ignored" > "$EV/results/old/x.json"
echo "lib" > "$EV/_fixtures/lib.sh"
expect_eq "evals/results/ is not hashed" "$(chk "$B1" "$TMP/head.json" --models sonnet | grep -c RERUN-CASE)" 2

echo "# project-instructions block and fixture workspaces (#310)"
EV2="$TMP/evals2"
mkdir -p "$EV2/_fixtures"
echo "lib" > "$EV2/_fixtures/lib.sh"
BEGIN_MARK="# BEGIN project-instructions: generated by evals/_fixtures/project-instructions.sh, do not edit"
mkcase2() {  # mkcase2 <case> <rules text>: prompt.md plus a case.yaml with a generated block
  mkdir -p "$EV2/$1"
  echo "prompt $1" > "$EV2/$1/prompt.md"
  printf 'name: %s\ncontext:\n  scaffold_script: fixture.sh\n\n%s\nexecution:\n  append_system_prompt: |-\n    %s\n# END project-instructions\n' "$1" "$BEGIN_MARK" "$2" > "$EV2/$1/case.yaml"
}
for c in case-01 case-02 case-03 case-04 case-05 case-06 case-07 case-08 case-09 case-10 gone; do mkcase2 "$c" "rules v1"; done
ws_json() {  # ws_json <case=hash>...: every EV2 case hashes as "same" unless named
  node -e 'const o = {}; for (const c of ["case-01","case-02","case-03","case-04","case-05","case-06","case-07","case-08","case-09","case-10","gone"]) o[c] = "same";
    for (const a of process.argv.slice(1)) { const i = a.indexOf("="); o[a.slice(0, i)] = a.slice(i + 1); } console.log(JSON.stringify(o));' "$@"
}
ws_json case-02=bbbb > "$TMP/ws-v1.json"
node "$BASE" write "$FX/worked-old" --out "$TMP/b2.json" --version 1.0.0 --evals-dir "$EV2" \
  --model-id sonnet=claude-sonnet-x --model-id haiku=claude-haiku-y --workspaces "$TMP/ws-v1.json"
node "$BASE" write "$FX/worked-new" --out "$TMP/h2.json" --version 1.1.0 --evals-dir "$EV2" --model-id sonnet=claude-sonnet-x
chk2() { node "$BASE" check "$1" "$2" --evals-dir "$EV2" "${@:3}"; }
expect_eq "baseline records inputs hashes and the workspace hashes it was given" \
  "$(jf "$TMP/b2.json" '[Object.keys(d.evals.inputs).length, d.evals.inputs["case-01"] !== d.evals.cases["case-01"], d.evals.workspaces["case-02"]]')" '[11,true,"bbbb"]'
for c in case-01 case-02 case-03 case-04 case-05 case-06 case-07 case-08 case-09 case-10 gone; do mkcase2 "$c" "rules v2, regenerated"; done
expect_eq "a regenerated project-instructions block alone re-runs nothing" \
  "$(chk2 "$TMP/b2.json" "$TMP/h2.json" --models sonnet | grep -c RERUN)" 0
expect_has "a block change on a baseline without inputs hashes still re-runs the case (old scheme)" \
  "$(chk2 "$B1" "$TMP/h2.json" --models sonnet --case case-01)" "RERUN-CASE case-01 evals/case-01/ changed since the baseline"
echo "new grader" > "$EV2/case-04/grader.md"
expect_has "any other change in the case directory re-runs it" \
  "$(chk2 "$TMP/b2.json" "$TMP/h2.json" --models sonnet)" "RERUN-CASE case-04 evals/case-04/ changed since the baseline (project instructions aside)"
rm "$EV2/case-04/grader.md"
echo "lib v2" > "$EV2/_fixtures/lib.sh"
expect_eq "a _fixtures/ change with workspace hashes stored asks for the current ones first" \
  "$(chk2 "$TMP/b2.json" "$TMP/h2.json" --models sonnet | tr '\n' '|')" \
  "WORKSPACES evals/_fixtures/ changed since the baseline; compare each case's workspace|"
expect_eq "same workspaces: the stored baseline is reused, nothing re-runs" \
  "$(chk2 "$TMP/b2.json" "$TMP/h2.json" --models sonnet --workspaces "$TMP/ws-v1.json" | cut -d' ' -f1 | tr '\n' '|')" "REUSE|"
ws_json case-02=b2b2 'case-03=!fixture.sh failed: boom' 'case-04=' > "$TMP/ws-v2.json"
node -e 'const f = process.argv[1], d = JSON.parse(require("fs").readFileSync(f, "utf8")); delete d["case-04"]; require("fs").writeFileSync(f, JSON.stringify(d));' "$TMP/ws-v2.json"
expect_eq "only the cases whose workspace changed, failed to build or has no hash re-run" \
  "$(chk2 "$TMP/b2.json" "$TMP/h2.json" --models sonnet --workspaces "$TMP/ws-v2.json" | grep RERUN-CASE | tr '\n' '|')" \
  "RERUN-CASE case-02 its fixture workspace changed since the baseline|RERUN-CASE case-03 its fixture workspace changed since the baseline: fixture.sh failed: boom|RERUN-CASE case-04 its fixture workspace changed since the baseline|"
expect_has "a Claude Code change still re-runs everything, before any workspace check" \
  "$(chk2 "$TMP/b2.json" "$TMP/head-patch.json" --models sonnet --workspaces "$TMP/ws-v1.json")" "RERUN sonnet Claude Code 2.1.284 -> 2.1.290"
expect_has "and so does a model id change" \
  "$(chk2 "$TMP/b2.json" "$TMP/head-newid.json" --models sonnet --workspaces "$TMP/ws-v1.json")" "RERUN sonnet resolved model claude-sonnet-x -> claude-sonnet-z"

echo "# fixture workspace hashes (workspaces.mjs)"
WS="$SRC_ROOT/scripts/evals/workspaces.mjs"
PD="$TMP/plugin"
mkdir -p "$PD/evals/_fixtures" "$PD/evals/git-case" "$PD/evals/plain" "$PD/evals/broken" "$PD/evals/noscaffold"
cat > "$PD/evals/_fixtures/lib.sh" <<'SH'
commit_all() { git init -q -b main . && git config user.email t@t && git config user.name t && git add -A && git commit -qm "$1"; }
SH
for c in git-case plain broken noscaffold; do echo "prompt" > "$PD/evals/$c/prompt.md"; done
for c in git-case plain broken; do printf 'context:\n  scaffold_script: fixture.sh\n' > "$PD/evals/$c/case.yaml"; done
# git-case saves `git log` output, so its files quote a commit id that changes on every build.
cat > "$PD/evals/git-case/fixture.sh" <<'SH'
. "$(dirname "${BASH_SOURCE[0]}")/../_fixtures/lib.sh"
echo one > a.txt; commit_all "first"; sleep 1; echo two > b.txt; commit_all "second"
git log --oneline > log.txt; git rev-parse HEAD > head.txt
SH
printf 'echo plain > p.txt\n' > "$PD/evals/plain/fixture.sh"
printf 'echo boom >&2; exit 3\n' > "$PD/evals/broken/fixture.sh"
node "$WS" "$PD" --out "$TMP/ws1.json"; RC=$?
node "$WS" "$PD" --out "$TMP/ws2.json"
expect_eq "exit 0 and one entry per case" "$RC $(jf "$TMP/ws1.json" 'Object.keys(d).join(" ")')" "0 broken git-case noscaffold plain"
expect_eq "building twice gives the same hashes, commit ids in files included" "$(cmp -s "$TMP/ws1.json" "$TMP/ws2.json" && echo same)" same
expect_eq "a failed fixture is recorded with its reason, a case without one as none" \
  "$(jf "$TMP/ws1.json" '[d.broken, d.noscaffold]')" '["!fixture.sh failed: boom","none"]'
printf 'echo plain v2 > p.txt\n' > "$PD/evals/plain/fixture.sh"
node "$WS" "$PD" --out "$TMP/ws3.json"
expect_eq "a changed workspace changes only that case's hash" \
  "$(node -e 'const [a, b] = process.argv.slice(1).map((f) => JSON.parse(require("fs").readFileSync(f, "utf8"))); console.log(Object.keys(a).filter((k) => a[k] !== b[k]).join(" "))' "$TMP/ws1.json" "$TMP/ws3.json")" plain
echo "# outside the masked commit id" >> "$PD/evals/git-case/fixture.sh"
printf 'echo "deadbeefcafe" > id.txt\n' >> "$PD/evals/git-case/fixture.sh"
node "$WS" "$PD" --out "$TMP/ws4.json"
expect_eq "a hex word that is no commit id still counts" "$([ "$(jf "$TMP/ws4.json" 'd["git-case"]')" != "$(jf "$TMP/ws3.json" 'd["git-case"]')" ] && echo changed)" changed
node "$WS" "$PD" --out "$TMP/ws5.json" --case 'pl*'
expect_eq "--case limits the cases" "$(jf "$TMP/ws5.json" 'Object.keys(d).join(" ")')" plain

echo "# capability cases are report-only (#310)"
EV3="$TMP/evals3"
for c in case-01 case-02 case-03 case-04 case-05 case-06 case-07 case-08 case-09 case-10; do
  mkdir -p "$EV3/$c"; printf -- '---\ntags: [skill:x, trigger, regression]\n---\n\nprompt\n' > "$EV3/$c/prompt.md"
done
tier3() { node "$BASE" write "$1" --out "$2" --version "$3" --evals-dir "$EV3"; }
tier3 "$FX/stable-old" "$TMP/t-old.json" 1.0.0
tier3 "$FX/broken2-new" "$TMP/t-new-reg.json" 1.1.0
cmp_json tier-reg "$TMP/t-old.json" "$TMP/t-new-reg.json"
expect_eq "regression-tier cases broken: regressed, as before" "$RC $(jf "$TMP/tier-reg.json" d.verdict)" "1 regressed"
printf -- '---\ntags:\n  - skill:x\n  - trigger\n  - capability\n---\n\nprompt\n' > "$EV3/case-01/prompt.md"
# A manual case (#714) is report-only like a capability case when it runs.
printf -- '---\ntags:\n  - skill:x\n  - manual\n---\n\nprompt\n' > "$EV3/case-02/prompt.md"
tier3 "$FX/broken2-new" "$TMP/t-new-cap.json" 1.1.0
expect_eq "the baseline records each case's tier (block-list tags too)" \
  "$(jf "$TMP/t-new-cap.json" '[d.evals.tiers["case-01"], d.evals.tiers["case-02"], d.evals.tiers["case-03"]]')" '["capability","capability","regression"]'
cmp_json tier-cap "$TMP/t-old.json" "$TMP/t-new-cap.json"
expect_eq "the same two cases broken as capability cases: no-change, exit 0" "$RC $(jf "$TMP/tier-cap.json" d.verdict)" "0 no-change"
expect_eq "capability cases stay out of the paired statistics and the regressed list" \
  "$(jf "$TMP/tier-cap.json" '[d.models.sonnet.n_paired, d.models.sonnet.regressed_cases, d.models.sonnet.report_only.cases.map(c => c.name)]')" \
  '[8,[],["case-01","case-02"]]'
expect_eq "their drop is still reported as a warning" "$(jf "$TMP/tier-cap.json" 'd.models.sonnet.warnings[0]')" \
  "capability case case-01: was PPP, now FFF (report-only, not counted)"
node "$CMP" "$TMP/t-old.json" "$TMP/t-new-cap.json" > "$TMP/tier-cap.txt"
expect_has "text: capability rows are marked report-only" "$(cat "$TMP/tier-cap.txt")" "capability, report-only: was PPP, now FFF"
expect_has "text: report-only summary line" "$(cat "$TMP/tier-cap.txt")" "report-only (capability) 2 case(s), not in the verdict · mean score 1.00 -> 0.67"
# One run per capability case (the release suite): k and pass^k come from the gating cases.
node -e '
  const fs = require("fs");
  const d = JSON.parse(fs.readFileSync(process.argv[1], "utf8"));
  for (const c of ["case-01", "case-02"]) for (const k of ["scores", "passed"]) d.models.sonnet.cases[c][k] = d.models.sonnet.cases[c][k].slice(0, 1);
  fs.writeFileSync(process.argv[2], JSON.stringify(d));
' "$TMP/t-new-cap.json" "$TMP/t-new-cap1.json"
cmp_json tier-cap1 "$TMP/t-old.json" "$TMP/t-new-cap1.json"
expect_eq "capability cases with 1 run: k stays 3, verdict unaffected" \
  "$RC $(jf "$TMP/tier-cap1.json" '[d.verdict, d.models.sonnet.k, d.models.sonnet.new.pass_hat_k]')" '0 ["no-change",3,1]'
node "$BASE" trend --head "$TMP/t-new-cap1.json" --out "$TMP/t-trend.jsonl"
expect_eq "trend: pass^k over the gating cases at their run count, capability cases counted apart" \
  "$(tail -1 "$TMP/t-trend.jsonl" | node -e 'const m=JSON.parse(require("fs").readFileSync(0,"utf8")).models.sonnet; console.log(JSON.stringify([m.cases, m.k, m["pass^k"], m.capability_cases]))')" '[10,3,1,2]'

echo "# old scores of capability cases (#927)"
# prov <in> <out> <version> [js]: a baseline with ids and workspace hashes.
prov() {
  node -e 'const fs = require("fs"); const d = JSON.parse(fs.readFileSync(process.argv[1], "utf8")); const [v, js] = [process.argv[3], process.argv[4]];
    d.version = v; d.tag = `v${v}`; d.judge_model_id = "j1"; d.models.sonnet.model_id = "s1"; delete d.models.sonnet.model_id_unresolved;
    const h = JSON.parse(fs.readFileSync(process.argv[5], "utf8")).evals; d.evals.inputs = { ...h.inputs }; d.evals.tiers = { ...h.tiers };
    d.evals.workspaces = Object.fromEntries(Object.keys(h.inputs).map((c) => [c, "w1"]));
    if (js) eval(js);
    fs.writeFileSync(process.argv[2], JSON.stringify(d));' "$1" "$2" "$3" "${4:-}" "$TMP/t-new-cap.json"
}
mkdir -p "$TMP/bl" "$TMP/gev"; cp -R "$EV3" "$TMP/gev/evals"; GEV="$TMP/gev/evals"
gg() { git -C "$TMP/gev" -c user.name=t -c user.email=t@example.com "$@"; }
mkdir -p "$GEV/_fixtures/shop"; echo a > "$GEV/_fixtures/shop/f"; echo a > "$GEV/_fixtures/other.sh"; echo "copy_tree shop" > "$GEV/case-01/fixture.sh"
gg init -q; gg add -A; gg commit -qm a; gg tag v1.0.0; gg tag v1.0.10
prov "$TMP/t-new-cap.json" "$TMP/bf-head.json" 1.1.0 'delete d.models.sonnet.cases["case-02"]; d.evals.workspaces["case-01"] = "w2"'
prov "$TMP/t-old.json" "$TMP/bl/v1.0.0.json" 1.0.0
prov "$TMP/t-old.json" "$TMP/bl/v1.0.10.json" 1.0.10 'for (const c of ["case-01", "case-03"]) delete d.models.sonnet.cases[c]; d.source = "rerun"'
prov "$TMP/t-old.json" "$TMP/bl/v1.1.0.json" 1.1.0
bf() { node "$BASE" backfill "${2:-$TMP/bl/v1.0.10.json}" "${1:-$TMP/bf-head.json}" --dir "$TMP/bl" --evals-dir "$GEV" --out "$TMP/bf.json"; }
has01() { jf "$TMP/bf.json" '"case-01" in d.models.sonnet.cases'; }
expect_eq "backfill: the last recorded score of a capability case, never from a newer release, whatever the plugin put in the workspace; a skipped one is counted" "$(bf)" \
  "sonnet: 1 capability case(s) of v1.0.10 did not run on HEAD
sonnet case-01: old score from v1.0.0"
expect_eq "backfill: regression cases are left as they are" \
  "$(jf "$TMP/bf.json" '["case-01", "case-02", "case-03", "case-04"].map((c) => c in d.models.sonnet.cases)')" '[true,false,false,true]'
for ch in 'd.evals.inputs["case-01"] = "x"' 'd.models.sonnet.model_id = "s2"' 'd.judge_model_id = "j2"'; do
  prov "$TMP/t-new-cap.json" "$TMP/bf-head2.json" 1.1.0 "$ch"
  out=$(bf "$TMP/bf-head2.json")
  expect_eq "backfill: no old score after ${ch%% =*} changed" "$(has01)" false
  case "$ch" in *model_id*s2*) expect_has "backfill: names the changed model" "$out" "MODEL sonnet s1 -> s2" ;; esac
done
echo b > "$GEV/_fixtures/other.sh"; bf > /dev/null
expect_eq "backfill: a changed fixture the case does not mention keeps its old score" "$(has01)" true
mv "$GEV/_fixtures/shop/f" "$GEV/_fixtures/f2"; gg add -A; bf > /dev/null
expect_eq "backfill: a file moved out of a mentioned fixture drops its old score" "$(has01)" false
mv "$GEV/_fixtures/f2" "$GEV/_fixtures/shop/f"; gg add -A
echo b > "$GEV/_fixtures/shop/f"; bf > /dev/null
expect_eq "backfill: a changed fixture the case mentions drops its old score" "$(has01)" false
prov "$TMP/t-old.json" "$TMP/bf-prev.json" 1.0.10
bf "$TMP/bf-head.json" "$TMP/bf-prev.json" > /dev/null
expect_eq "backfill: a score this check just re-ran on the previous tag stays" "$(has01)" true

# A whole-suite re-run (case-03 only) merged into a baseline.
kept() {
  node "$BASE" write "$TMP/one" --out "$TMP/kept.json" --version 1.0.0 --source rerun --evals-dir "$EV3" --merge-into "$TMP/bl/v1.0.0.json" \
    --replace-models sonnet --model-id "sonnet=$1" > /dev/null
  jf "$TMP/kept.json" '["case-01", "case-02", "case-04"].map((c) => c in d.models.sonnet.cases)'
}
rm -rf "$TMP/one"; cp -R "$FX/k5-c3" "$TMP/one"
node -e 'const fs = require("fs"); const f = process.argv[1]; const d = JSON.parse(fs.readFileSync(f, "utf8")); d.cases = d.cases.slice(0, 1); d.cases[0].name = "case-03"; fs.writeFileSync(f, JSON.stringify(d));' \
  "$(find "$TMP/one" -name aggregate-result.json | head -1)"
node -e 'const fs = require("fs"); const f = process.argv[1]; const d = JSON.parse(fs.readFileSync(f, "utf8")); delete d.judge_model_id; fs.writeFileSync(f, JSON.stringify(d));' "$TMP/bl/v1.0.0.json"
expect_eq "a whole-suite re-run keeps the stored capability results of the same model" "$(kept s1)" '[true,true,false]'
expect_eq "and drops them when the model changed" "$(kept s2)" '[false,false,false]'

printf '%s\n' '{"version":"1.0.0"}' '{"version":"1.0.9"}' '{"version":"1.0.10","skipped":"x"}' '{"version":"1.1.0-rc.2"}' '{"version":"1.1.0-rc.10"}' '{"version":"1.1.0"}' > "$TMP/m.jsonl"
m() { node "$BASE" measured --trend "$TMP/m.jsonl" --version "$1"; }
expect_eq "measured: the newest release that did not skip its check" "$(m 1.0.10) $(m 1.1.0-rc.1) $(m 1.1.0-rc.11) $(m 1.1.0) $(m 0.9.0)" "v1.0.9 v1.0.9 v1.1.0-rc.10 v1.1.0 "
want=$(jf "$TMP/bl/v1.1.0.json" '(Object.values(d.models.sonnet.cases).reduce((s, c) => s + c.cost_usd / c.scores.length, 0) * 5).toFixed(2)')
expect_eq "estimate --runs scales each case's recorded cost per run" \
  "$(node "$BASE" estimate --dir "$TMP/bl" --evals-dir "$EV3" --models sonnet --runs 5)" "$want"
expect_eq "estimate: no baselines" "$(node "$BASE" estimate --dir "$TMP/nope" --evals-dir "$EV3" --models sonnet)" "0.00"
expect_eq "trend: the regression cases' own figures" \
  "$(tail -1 "$TMP/t-trend.jsonl" | node -e 'const r=JSON.parse(require("fs").readFileSync(0,"utf8")).models.sonnet.regression; console.log(r.cases, r.pass_rate, r.mean_score, r.cost_usd > 0)')" "8 1 1 true"

echo "# merge a partial rerun"
node "$BASE" write "$FX/k5-c3" --out "$TMP/merged.json" --version 1.0.0 --source rerun --evals-dir "$EV" \
  --merge-into "$B1" --replace-models sonnet
expect_eq "a replaced model loses its old cases, other models kept" \
  "$(jf "$TMP/merged.json" '[d.source, Object.keys(d.models.sonnet.cases).length, Object.keys(d.models.haiku.cases).length]')" '["rerun",1,1]'
node "$BASE" write "$FX/k5-c3" --out "$TMP/merged2.json" --version 1.0.0 --source rerun --evals-dir "$EV" --merge-into "$B1"
expect_eq "a case rerun merges into the model's stored cases" \
  "$(jf "$TMP/merged2.json" '[Object.keys(d.models.sonnet.cases).length, d.models.sonnet.cases["case-06"].scores]')" \
  '[12,[1,0.7,1]]'

echo "# trend line"
node "$CMP" "$B1" "$TMP/head.json" --json --old-label "v1.0.0 (stored baseline)" > "$TMP/c.json"
T="$TMP/q/trend.jsonl"
node "$BASE" trend --head "$TMP/head.json" --compare "$TMP/c.json" --gate false --out "$T"
expect_eq "one line appended" "$(wc -l < "$T" | tr -d ' ')" 1
L=$(head -1 "$T"); echo "$L" > "$TMP/line.json"
expect_eq "trend: version, vs, verdict, gate" "$(jf "$TMP/line.json" '[d.version, d.vs, d.verdict, d.gate, d.claude_code]')" \
  '["1.1.0","v1.0.0 (stored baseline)","improved",false,"2.1.284"]'
expect_eq "trend: per-model stats" \
  "$(jf "$TMP/line.json" '(({cases, pass_rate, k, mean_score, cost_usd, duration_s, flaky}) => ({cases, pass_rate, "pass^k": d.models.sonnet["pass^k"], k, mean_score, cost_usd, duration_s, flaky}))(d.models.sonnet)')" \
  '{"cases":11,"pass_rate":0.4545,"pass^k":0.3636,"k":3,"mean_score":0.9091,"cost_usd":3.63,"duration_s":60,"flaky":["case-09","case-10"]}'
expect_eq "trend: paired delta vs the previous release" "$(jf "$TMP/line.json" d.models.sonnet.paired_delta_vs_prev)" \
  '{"mean":0.11,"ci":[0.04,0.18],"sign_p":0.0703,"n":10,"regressed_cases":[],"verdict":"improved"}'
node "$BASE" trend --head "$TMP/head.json" --compare "$TMP/c.json" --gate false --out "$T"
expect_eq "re-recording a version replaces its line" "$(wc -l < "$T" | tr -d ' ')" 1
node "$BASE" skip --version 1.2.0 --reason "usage limit reached" --out "$T"
expect_eq "skip line records the reason" "$(tail -1 "$T" | node -e 'const d=JSON.parse(require("fs").readFileSync(0,"utf8")); console.log(d.version + "|" + d.skipped + "|" + /^\d{4}-\d\d-\d\d$/.test(d.date))')" \
  "1.2.0|usage limit reached|true"

echo
echo "eval-compare: $pass passed, $fail failed"
[ "$fail" = 0 ]
