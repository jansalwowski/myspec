#!/usr/bin/env bash
# Deterministic tests for the release verdict (scripts/evals/compare.mjs)
# and the baseline/trend files (scripts/evals/baseline.mjs). No model calls.
#
# Fixtures: scripts/tests/fixtures/eval-compare/<set>/<model>/aggregate-result.json
#   worked-old/new  10 cases in both, 3 runs each, plus one case only in each set
#                   and a haiku model only in old. Score changes +.3 +.2 +.2 +.1
#                   +.1 +.1 0 0 -.1 +.2: mean +0.11.
#   k5-c3           one case, 5 runs, 3 passing.
#   stable-old      10 cases passing every run; broken1-new / broken2-new make
#                   1 / 2 of them fail every run.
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

cmp_json() {  # cmp_json <name> <old|-> <new> [args...]: writes $TMP/<name>.json, sets RC
  local name="$1"; shift
  node "$CMP" "$@" --json > "$TMP/$name.json" 2> "$TMP/$name.err"
  RC=$?
}

echo "# the rule"
# judged <case>...: the verdict on 10 cases, PASS each, with the first ones as
# given (P/F per run): "<verdict> <failed every run> <failed the first run> <warnings>".
judged() {
  COMPARE="$CMP" RUNS="$*" node --input-type=module -e '
    const given = process.env.RUNS.split(" ");
    const { judge } = await import(process.env.COMPARE);
    const runs = (s) => ({ passed: [...s].map((x) => x === "P") });
    const cases = Object.fromEntries(Array.from({ length: 10 }, (_, i) => [`c${i}`, runs(given[i] || "P")]));
    const r = judge(cases);
    console.log(r.verdict, r.failed_every_run.length, r.failed_first_run.length, r.warnings.length);'
}
expect_eq "every case passes: passed" "$(judged)" "passed 0 0 0"
expect_eq "1 case fails every run: passed with a warning" "$(judged FFF)" "passed 1 1 1"
expect_eq "2 cases fail every run: failed" "$(judged FFF FFF)" "failed 2 2 0"
expect_eq "5 cases fail the first run and recover: passed" "$(judged FPP FPP FPF FFP FPP)" "passed 0 5 0"
expect_eq "6 cases fail the first run: failed" "$(judged FPP FPP FPF FFP FPP FPP)" "failed 0 6 0"
expect_eq "a later failed run does not count (--runs N)" "$(judged PFF PFF PFF PFF PFF PFF PFF)" "passed 0 0 0"
expect_eq "a failed run that was not retried is every run (--runs 1)" "$(judged F F)" "failed 2 2 0"

echo "# verdict and exit status"
cmp_json broken2 "$FX/stable-old" "$FX/broken2-new"
expect_eq "2 cases failing every run: failed, exit 1" "$RC $(jf "$TMP/broken2.json" d.verdict)" "1 failed"
expect_eq "the failed cases are named" "$(jf "$TMP/broken2.json" '[d.models.sonnet.failed_every_run, d.models.sonnet.reasons.length]')" '[["case-01","case-02"],1]'
cmp_json broken2-alone - "$FX/broken2-new"
expect_eq "the same verdict without old results" "$RC $(jf "$TMP/broken2-alone.json" '[d.verdict, d.old, d.models.sonnet.n_paired]')" '1 ["failed",null,0]'
cmp_json broken2-same "$FX/broken2-new" "$FX/broken2-new"
expect_eq "and when the old results are as bad" "$RC $(jf "$TMP/broken2-same.json" d.verdict)" "1 failed"
cmp_json broken1 "$FX/stable-old" "$FX/broken1-new"
expect_eq "1 case: passed with a warning, exit 0" "$RC $(jf "$TMP/broken1.json" '[d.verdict, d.models.sonnet.warnings.length]')" '0 ["passed",1]'
cmp_json four - "$FX/broken2-new" --case 'case-0[1-4]'
expect_eq "4 cases, 2 of them broken: insufficient-data (minimum 5), exit 0" "$RC $(jf "$TMP/four.json" d.verdict)" "0 insufficient-data"
cmp_json gated - "$FX/broken2-new" --gate-models haiku
expect_eq "a model that does not gate has no verdict, exit 0" \
  "$RC $(jf "$TMP/gated.json" '[d.verdict, d.models.sonnet.verdict, d.models.sonnet.reasons, d.models.sonnet.failed_every_run.length]')" '0 ["report-only","report-only",[],2]'

echo "# old scores stand next to the new ones"
cmp_json worked "$FX/worked-old" "$FX/worked-new"
W="$TMP/worked.json"
expect_eq "mean change over the cases in both" "$(jf "$W" '[d.models.sonnet.n_paired, d.models.sonnet.mean_delta]')" "[10,0.11]"
expect_eq "per-case change, null for a new case" "$(jf "$W" 'd.models.sonnet.rows.map(c => c.name + "=" + c.diff).join(" ")')" \
  "added=null case-01=0.3 case-02=0.2 case-03=0.2 case-04=0.1 case-05=0.1 case-06=0.1 case-07=0 case-08=0 case-09=-0.1 case-10=0.2"
expect_eq "a case only in old is reported" "$(jf "$W" d.models.sonnet.only_old)" '["gone"]'
expect_eq "a model only in old is left out" "$(jf "$W" 'Object.keys(d.models)')" '["sonnet"]'
node "$CMP" "$FX/stable-old" "$FX/broken2-new" > "$TMP/broken2.txt"
expect_has "text: case row with run pattern and what failed" "$(cat "$TMP/broken2.txt")" "PPP       FFF       FAILED EVERY RUN"
expect_has "text: the change is marked as outside the verdict" "$(cat "$TMP/broken2.txt")" "over 10 (not in the verdict)"
expect_has "text: verdict" "$(cat "$TMP/broken2.txt")" "Verdict: failed"

echo "# calibration (Monte Carlo, seeded; RELEASING.md records the numbers)"
CAL=$(node "$SRC_ROOT/scripts/evals/calibrate.mjs" --trials 2000 --json)
echo "     $CAL"
BOUNDS=("nothing changed <= 1" "1 case broken <= 5" "2 cases broken >= 99" "10 cases pass 50% >= 55" "15 cases pass 50% >= 85")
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
  if [ "$held" = yes ]; then ok "blocked: $b ($pct%)"; else nok "blocked: $b" "$pct%"; fi
done <<< "$HELD"

echo "# the recorded releases"
# Only those the rule was set on: a later one can be recorded after a failed
# verdict that the maintainer accepted. Not a file with source "rerun": an old plugin on a later release's cases.
# A rule change that would have blocked one of these needs a reason.
expect_eq "no recorded release fails" "$(COMPARE="$CMP" RESULTS="$SRC_ROOT/scripts/evals/results.mjs" node --input-type=module -e '
  import fs from "node:fs";
  const { compare } = await import(process.env.COMPARE);
  const { loadSet } = await import(process.env.RESULTS);
  const dir = process.argv[1];
  const files = fs.readdirSync(dir).filter((f) => f.endsWith(".json") && loadSet(`${dir}/${f}`).source === "release" && f.localeCompare("v3.22.0.json", "en", { numeric: true }) <= 0);
  const bad = files.filter((f) => compare(null, loadSet(`${dir}/${f}`), { gateModels: ["sonnet"] }).verdict !== "passed");
  console.log(files.length > 10, bad.join(" "));' "$SRC_ROOT/quality/baselines")" "true "

echo "# bad input"
cmp_json missing "$TMP/nope" "$FX/worked-new"
expect_eq "missing set: exit 2" "$RC" 2
cmp_json glob "$FX/worked-old" "$FX/worked-new" --case 'case-0[!1-7]'
expect_eq "--case takes a shell glob with brackets" "$(jf "$TMP/glob.json" 'd.models.sonnet.rows.map(c => c.name)')" '["case-08","case-09"]'
cmp_json glob3 "$FX/worked-old" "$FX/worked-new" --case 'zzz*'
expect_eq "--case matching nothing: exit 2" "$RC" 2
cmp_json badflag - "$FX/worked-new" --seed 1
expect_eq "unknown option: exit 2" "$RC" 2
node -e 'const fs=require("fs");const d=JSON.parse(fs.readFileSync(process.argv[1],"utf8"));d.models.sonnet.cases["case-a"]={scores:[],passed:[],cost_usd:0,duration_s:0};fs.writeFileSync(process.argv[2],JSON.stringify(d))' \
  "$SRC_ROOT/quality/baselines/v3.22.0.json" "$TMP/norun-set.json"
cmp_json norun - "$TMP/norun-set.json"
expect_eq "a regression case without a scored run: exit 2, never a pass" "$RC" 2
expect_has "and it is named" "$(cat "$TMP/norun.err")" "no scored run of case-a"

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
expect_eq "baseline hashes the inputs of the cases it ran" \
  "$(jf "$B1" '[Object.keys(d.evals.inputs).length, "added" in d.evals.inputs, /^[0-9a-f]{16}$/.test(d.evals.inputs["case-01"])]')" '[11,false,true]'

node "$BASE" write "$FX/worked-old" --out "$TMP/noid.json" --version 1.0.0 --evals-dir "$EV" --model-id 'sonnet=!probe failed: offline'
expect_eq "an unresolved model id is stored with its reason, never as null" \
  "$(jf "$TMP/noid.json" '["model_id" in d.models.sonnet, d.models.sonnet.model_id_unresolved, d.models.haiku.model_id_unresolved]')" \
  '[false,"probe failed: offline","no --model-id given"]'

node "$CMP" "$B1" "$FX/worked-new" --json > "$TMP/from-baseline.json"
expect_eq "a stored baseline compares exactly like the raw results" \
  "$(jf "$TMP/from-baseline.json" d.models)" "$(jf "$W" d.models)"

hw() { node "$BASE" write "$1" --out "$2" --version 1.1.0 --evals-dir "$EV" "${@:3}"; }
hw "$FX/worked-new" "$TMP/head.json" --model-id sonnet=claude-sonnet-x

echo "# tool grants (#723)"
grants() { node --input-type=module -e 'const { evalsHashes } = await import(process.argv[1]); console.log(evalsHashes(process.argv[2]).grants);' "$SRC_ROOT/scripts/evals/results.mjs" "$EV"; }
printf '# a comment\nWrite\nBash(git diff:*)\n' > "$EV/grants.txt"; G1=$(grants)
printf '# another comment\n\nWrite\n  Bash(git diff:*)  \n' > "$EV/grants.txt"
expect_eq "a comment or blank-line change keeps the grants hash" "$(grants)" "$G1"
printf 'Write\nBash(git diff:*)\nBash(git log:*)\n' > "$EV/grants.txt"; G2=$(grants)
# The with/without lift ran with the grants too: a grant change measures it again.
withlift() {  # withlift <in> <out> <grants hash>
  node -e 'const fs=require("fs");const d=JSON.parse(fs.readFileSync(process.argv[1],"utf8"));d.lift={sonnet:{model_id:"claude-sonnet-x",measured_on:"1.0.0",tags:["lift"],runs:null,inputs:{},grants:process.argv[3],cases:{}}};fs.writeFileSync(process.argv[2],JSON.stringify(d))' "$1" "$2" "$3"
}
withlift "$B1" "$TMP/gl-old.json" "$G1"
withlift "$B1" "$TMP/gl-new.json" "$G2"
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
expect_eq "baseline records the plugin location" "$(jf "$TMP/loc-o.json" d.plugin_location)" other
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

echo "# project-instructions block (#310)"
BEGIN_MARK="# BEGIN project-instructions: generated by evals/_fixtures/project-instructions.sh, do not edit"
inputs01() {  # inputs01 <rules text>: case-01's inputs hash with that generated block
  printf 'name: x\n\n%s\nexecution:\n  append_system_prompt: |-\n    %s\n# END project-instructions\n' "$BEGIN_MARK" "$1" > "$EV/case-01/case.yaml"
  node --input-type=module -e 'const { evalsHashes } = await import(process.argv[1]); console.log(evalsHashes(process.argv[2]).inputs["case-01"]);' "$SRC_ROOT/scripts/evals/results.mjs" "$EV"
}
I1=$(inputs01 "rules v1")
expect_eq "a regenerated block keeps the inputs hash" "$(inputs01 "rules v2, regenerated")" "$I1"
echo "new grader" > "$EV/case-01/grader.md"
expect_eq "any other change in the case directory changes it" "$([ "$(inputs01 "rules v1")" != "$I1" ] && echo changed)" changed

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
expect_eq "2 regression cases broken: failed" "$RC $(jf "$TMP/tier-reg.json" d.verdict)" "1 failed"
printf -- '---\ntags:\n  - skill:x\n  - trigger\n  - capability\n---\n\nprompt\n' > "$EV3/case-01/prompt.md"
# A manual case (#714) is report-only like a capability case when it runs.
printf -- '---\ntags:\n  - skill:x\n  - manual\n---\n\nprompt\n' > "$EV3/case-02/prompt.md"
tier3 "$FX/broken2-new" "$TMP/t-new-cap.json" 1.1.0
expect_eq "the baseline records each case's tier (block-list tags too)" \
  "$(jf "$TMP/t-new-cap.json" '[d.evals.tiers["case-01"], d.evals.tiers["case-02"], d.evals.tiers["case-03"]]')" '["capability","capability","regression"]'
cmp_json tier-cap "$TMP/t-old.json" "$TMP/t-new-cap.json"
expect_eq "the same two cases broken as capability cases: passed, exit 0" "$RC $(jf "$TMP/tier-cap.json" d.verdict)" "0 passed"
expect_eq "capability cases stay out of the counts and the mean change" \
  "$(jf "$TMP/tier-cap.json" '[d.models.sonnet.cases, d.models.sonnet.n_paired, d.models.sonnet.failed_first_run, d.models.sonnet.rows.filter(c => c.report_only).map(c => c.name)]')" \
  '[8,8,[],["case-01","case-02"]]'
node "$CMP" "$TMP/t-old.json" "$TMP/t-new-cap.json" > "$TMP/tier-cap.txt"
expect_has "text: their rows are marked" "$(grep '^case-01' "$TMP/tier-cap.txt")" "FFF       report-only"
# One run per capability case (the release suite): the trend line takes k and pass^k from the gating cases.
node -e '
  const fs = require("fs");
  const d = JSON.parse(fs.readFileSync(process.argv[1], "utf8"));
  for (const c of ["case-01", "case-02"]) for (const k of ["scores", "passed"]) d.models.sonnet.cases[c][k] = d.models.sonnet.cases[c][k].slice(0, 1);
  fs.writeFileSync(process.argv[2], JSON.stringify(d));
' "$TMP/t-new-cap.json" "$TMP/t-new-cap1.json"
node "$BASE" trend --head "$TMP/t-new-cap1.json" --out "$TMP/t-trend.jsonl"
expect_eq "trend: pass^k over the gating cases at their run count, capability cases counted apart" \
  "$(tail -1 "$TMP/t-trend.jsonl" | node -e 'const m=JSON.parse(require("fs").readFileSync(0,"utf8")).models.sonnet; console.log(JSON.stringify([m.cases, m.k, m["pass^k"], m.capability_cases]))')" '[10,3,1,2]'

echo "# old scores of capability cases (#927)"
# prov <in> <out> <version> [js]: a baseline with ids.
prov() {
  node -e 'const fs = require("fs"); const d = JSON.parse(fs.readFileSync(process.argv[1], "utf8")); const [v, js] = [process.argv[3], process.argv[4]];
    d.version = v; d.tag = `v${v}`; d.judge_model_id = "j1"; d.models.sonnet.model_id = "s1"; delete d.models.sonnet.model_id_unresolved;
    const h = JSON.parse(fs.readFileSync(process.argv[5], "utf8")).evals; d.evals.inputs = { ...h.inputs }; d.evals.tiers = { ...h.tiers };
    if (js) eval(js);
    fs.writeFileSync(process.argv[2], JSON.stringify(d));' "$1" "$2" "$3" "${4:-}" "$TMP/t-new-cap.json"
}
mkdir -p "$TMP/bl" "$TMP/gev"; cp -R "$EV3" "$TMP/gev/evals"; GEV="$TMP/gev/evals"
gg() { git -C "$TMP/gev" -c user.name=t -c user.email=t@example.com "$@"; }
mkdir -p "$GEV/_fixtures/shop"; echo a > "$GEV/_fixtures/shop/f"; echo a > "$GEV/_fixtures/other.sh"; echo "copy_tree shop" > "$GEV/case-01/fixture.sh"
gg init -q; gg add -A; gg commit -qm a; gg tag v1.0.0; gg tag v1.0.10
prov "$TMP/t-new-cap.json" "$TMP/bf-head.json" 1.1.0 'delete d.models.sonnet.cases["case-02"]'
prov "$TMP/t-old.json" "$TMP/bl/v1.0.0.json" 1.0.0
prov "$TMP/t-old.json" "$TMP/bl/v1.0.10.json" 1.0.10 'for (const c of ["case-01", "case-03"]) delete d.models.sonnet.cases[c]'
prov "$TMP/t-old.json" "$TMP/bl/v1.1.0.json" 1.1.0
bf() { node "$BASE" backfill "${2:-$TMP/bl/v1.0.10.json}" "${1:-$TMP/bf-head.json}" --dir "$TMP/bl" --evals-dir "$GEV" --out "$TMP/bf.json"; }
has01() { jf "$TMP/bf.json" '"case-01" in d.models.sonnet.cases'; }
expect_eq "backfill: the last recorded score of a capability case, never from a newer release; a skipped one is counted" "$(bf)" \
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

printf '%s\n' '{"version":"1.0.0"}' '{"version":"1.0.9"}' '{"version":"1.0.10","skipped":"x"}' '{"version":"1.1.0-rc.2"}' '{"version":"1.1.0-rc.10"}' '{"version":"1.1.0"}' > "$TMP/m.jsonl"
m() { node "$BASE" measured --trend "$TMP/m.jsonl" --version "$1"; }
expect_eq "measured: the newest release that did not skip its check" "$(m 1.0.10) $(m 1.1.0-rc.1) $(m 1.1.0-rc.11) $(m 1.1.0) $(m 0.9.0)" "v1.0.9 v1.0.9 v1.1.0-rc.10 v1.1.0 "
want=$(jf "$TMP/bl/v1.1.0.json" '(Object.values(d.models.sonnet.cases).reduce((s, c) => s + c.cost_usd / c.scores.length, 0) * 5).toFixed(2)')
expect_eq "estimate --runs scales each case's recorded cost per run" \
  "$(node "$BASE" estimate --dir "$TMP/bl" --evals-dir "$EV3" --models sonnet --runs 5)" "$want"
expect_eq "estimate: no baselines" "$(node "$BASE" estimate --dir "$TMP/nope" --evals-dir "$EV3" --models sonnet)" "0.00"
expect_eq "trend: the regression cases' own figures" \
  "$(tail -1 "$TMP/t-trend.jsonl" | node -e 'const r=JSON.parse(require("fs").readFileSync(0,"utf8")).models.sonnet.regression; console.log(r.cases, r.pass_rate, r.mean_score, r.cost_usd > 0)')" "8 1 1 true"

echo "# trend line"
node "$CMP" "$B1" "$TMP/head.json" --json --old-label v1.0.0 > "$TMP/c.json"
T="$TMP/q/trend.jsonl"
node "$BASE" trend --head "$TMP/head.json" --compare "$TMP/c.json" --gate false --out "$T"
expect_eq "one line appended" "$(wc -l < "$T" | tr -d ' ')" 1
L=$(head -1 "$T"); echo "$L" > "$TMP/line.json"
expect_eq "trend: version, vs, verdict, gate" "$(jf "$TMP/line.json" '[d.version, d.vs, d.verdict, d.gate, d.claude_code]')" \
  '["1.1.0","v1.0.0","failed",false,"2.1.284"]'
expect_eq "trend: per-model stats" \
  "$(jf "$TMP/line.json" '(({cases, pass_rate, k, mean_score, cost_usd, duration_s, flaky}) => ({cases, pass_rate, "pass^k": d.models.sonnet["pass^k"], k, mean_score, cost_usd, duration_s, flaky}))(d.models.sonnet)')" \
  '{"cases":11,"pass_rate":0.4545,"pass^k":0.3636,"k":3,"mean_score":0.9091,"cost_usd":3.63,"duration_s":60,"flaky":["case-09","case-10"]}'
expect_eq "trend: the verdict's own numbers" "$(jf "$TMP/line.json" d.models.sonnet.release)" \
  '{"verdict":"failed","failed_every_run":["case-01","case-02","case-03","case-04","case-05"],"failed_first_run":["case-01","case-02","case-03","case-04","case-05"],"mean_delta":0.11,"n_paired":10}'
node "$BASE" trend --head "$TMP/head.json" --compare "$TMP/c.json" --gate false --out "$T"
expect_eq "re-recording a version replaces its line" "$(wc -l < "$T" | tr -d ' ')" 1
node "$BASE" skip --version 1.2.0 --reason "usage limit reached" --out "$T"
expect_eq "skip line records the reason" "$(tail -1 "$T" | node -e 'const d=JSON.parse(require("fs").readFileSync(0,"utf8")); console.log(d.version + "|" + d.skipped + "|" + /^\d{4}-\d\d-\d\d$/.test(d.date))')" \
  "1.2.0|usage limit reached|true"

echo
echo "eval-compare: $pass passed, $fail failed"
[ "$fail" = 0 ]
