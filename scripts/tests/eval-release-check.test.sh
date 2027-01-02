#!/usr/bin/env bash
# Deterministic tests for scripts/evals/release-check.sh: the verdict, the
# failed cases explained on the previous tag in a temporary worktree, staging
# and --record, cleanup, interrupts, the gate and exit codes.
#
# No model calls: `claude` is a stub (MYSPEC_EVAL_CLAUDE). `plugin eval` writes
# an aggregate-result.json with one case per <plugin-dir>/evals/*/prompt.md
# (filtered by --case), every run scoring the number in
# <plugin-dir>/STUB_SCORE_<model> if present, else <plugin-dir>/STUB_SCORE,
# and logs "EVAL HEAD|PREV <dir> <model> <case glob>". HEAD is the run whose
# plugin dir holds STUB_HEAD, an untracked file only the fixture's working
# tree has (run.sh evaluates a snapshot of it, #311), and "IGNORED" is logged
# when the plugin dir holds the fixture's gitignored local/ directory. `-p` answers the
# model-id probe with stub-<model>-$STUB_MODEL_REV_<model> (default a), or
# fails when STUB_PROBE_FAIL is set. On HEAD, the first run of the case named
# by STUB_ERROR_HEAD ends in an error, except in an infra-retry output dir
# unless STUB_ERROR_STICKY is set.
#
# Usage: scripts/tests/eval-release-check.test.sh

set -uo pipefail
# shellcheck source=lib/tests/parts.sh
. "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../lib/tests" && pwd)/parts.sh"
parts "1 2 3 4" "$@"

SRC_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
TMP=$(cd "$(mktemp -d)" && pwd -P)
trap 'rm -rf "$TMP"' EXIT

pass=0 fail=0
ok() { pass=$((pass + 1)); echo "ok   $1"; }
nok() { fail=$((fail + 1)); echo "FAIL $1"; [ -n "${2:-}" ] && printf '%s\n' "$2" | sed 's/^/     /'; }
expect_eq() { if [ "$2" = "$3" ]; then ok "$1"; else nok "$1" "expected: [$3]"$'\n'"actual:   [$2]"; fi; }
expect_has() { if grep -qF -- "$3" <<< "$2"; then ok "$1"; else nok "$1" "missing [$3] in:"$'\n'"$2"; fi; }
jf() { node -e 'const d = JSON.parse(require("fs").readFileSync(process.argv[1], "utf8")); const v = eval(process.argv[2]); console.log(typeof v === "object" ? JSON.stringify(v) : v)' "$1" "$2"; }
sum() { if [ -f "$1" ]; then cksum < "$1" | tr -d ' \t'; else echo missing; fi; }

# ------------------------------------------------------------ stub claude

STUB="$TMP/stub-claude"
STUB_LOG="$TMP/stub.log"
cat > "$STUB" <<'JS'
#!/usr/bin/env node
const fs = require('fs');
const path = require('path');
const a = process.argv.slice(2);
const env = process.env;
const log = (s) => fs.appendFileSync(env.STUB_LOG, s + '\n');
const opt = (name) => (a.indexOf(name) >= 0 ? a[a.indexOf(name) + 1] : undefined);
const sleep = (s) => Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, Number(s) * 1000);
if (a[0] === 'auth') { console.log('{"loggedIn": true}'); process.exit(0); }
if (a[0] === '-p') {
  log(`PROBE ${opt('--model')}`);
  if (env.STUB_PROBE_FAIL) { console.error('probe: offline'); process.exit(1); }
  console.log(JSON.stringify({ result: 'OK', modelUsage: { [`stub-${opt('--model')}-${env['STUB_MODEL_REV_' + opt('--model')] || 'a'}`]: { costUSD: 0.01 } } }));
  process.exit(0);
}
if (a[0] === 'plugin' && a[1] === 'eval') {
  const dir = a[2];
  const isHead = fs.existsSync(path.join(dir, 'STUB_HEAD'));
  if (fs.existsSync(path.join(dir, 'local'))) log('IGNORED');
  const glob = opt('--case');
  log(`EVAL ${isHead ? 'HEAD' : 'PREV'} ${dir} ${opt('--model')} ${glob || '-'}`);
  log(`RUNS ${isHead ? 'HEAD' : 'PREV'} ${opt('--model')} ${glob || '-'} ${opt('--runs') || 'own'}`);
  const nap = isHead ? env.STUB_SLEEP_HEAD : env.STUB_SLEEP_PREV;
  if (nap) { fs.writeFileSync(env.STUB_LOG + '.started', `${process.pid} ${dir}`); sleep(nap); }
  if ((isHead && env.STUB_FAIL_HEAD) || (!isHead && env.STUB_FAIL_PREV)) { console.error('boom'); process.exit(2); }
  const perModel = path.join(dir, `STUB_SCORE_${opt('--model')}`);
  const q = Number(fs.readFileSync(fs.existsSync(perModel) ? perModel : path.join(dir, 'STUB_SCORE'), 'utf8'));
  // Run count: --runs, else the case's `runs:` line, else 3 (as claude does).
  // --tag (repeatable) keeps the cases whose tags line names any of them.
  const prompt = (c) => fs.readFileSync(path.join(dir, 'evals', c, 'prompt.md'), 'utf8');
  const runsOf = (c) => Number(opt('--runs') ?? (prompt(c).match(/^runs: *(\d+)/m) || [, 3])[1]);
  const tags = a.flatMap((x, i) => (a[i - 1] === '--tag' ? [x] : []));
  if (tags.length) log(`TAGS ${opt('--model')} ${tags.join(',')}`);
  const cases = fs.readdirSync(path.join(dir, 'evals')).filter((c) => fs.existsSync(path.join(dir, 'evals', c, 'prompt.md')))
    .filter((c) => !glob || new RegExp('^' + glob.replace(/\*/g, '.*').replace(/\[!/g, '[^') + '$').test(c))
    .filter((c) => !tags.length || tags.some((t) => new RegExp(`^tags:.*\\b${t}\\b`, 'm').test(prompt(c)))).sort();
  log(`CASES ${isHead ? 'HEAD' : 'PREV'} ${cases.join(',')}`);
  const out = opt('--output-dir');
  fs.mkdirSync(out, { recursive: true });
  // --ablation with-without adds a no-plugin arm scoring
  // <plugin-dir>/STUB_SCORE_WITHOUT_<case>, else STUB_SCORE_WITHOUT, else 0.
  const ablation = opt('--ablation') === 'with-without';
  if (ablation) {
    log(`ABLATION ${opt('--model')} ${glob || '-'} ${opt('--runs') || 'own'} ${tags.join(',') || '-'}`);
    if (env.STUB_FAIL_ABLATION) { console.error('boom'); process.exit(2); }
  }
  const without = (c) => {
    const f = [`STUB_SCORE_WITHOUT_${c}`, 'STUB_SCORE_WITHOUT'].map((n) => path.join(dir, n)).find((p) => fs.existsSync(p));
    const s = f ? Number(fs.readFileSync(f, 'utf8')) : 0;
    return Array.from({ length: runsOf(c) }, () => ({ score: s, costUsd: 0.05, judgeCostUsd: 0, durationSeconds: 5, error: null,
      graders: [{ name: 'g', passed: s >= 1, scored: true }] }));
  };
  fs.writeFileSync(path.join(out, 'aggregate-result.json'), JSON.stringify({
    schemaVersion: 1, claudeVersion: env.STUB_CC_VERSION || '2.1.284', durationSeconds: 20, partial: Boolean(ablation && env.STUB_PARTIAL_ABLATION),
    suite: { modelOverride: opt('--model'), judgeModel: 'sonnet' },
    cases: cases.map((name) => ({ name, graders: [], aggregates: { score: q },
      arms: { with: Array.from({ length: runsOf(name) }, (_, i) => ({ score: q, costUsd: 0.1, judgeCostUsd: 0, durationSeconds: 5,
        error: !isHead && name === env.STUB_SCAFFOLD_FAIL_PREV ? 'scaffold failed (exit 1): cp: framework-files/x.md: No such file or directory'
          : isHead && i === 0 && name === env.STUB_ERROR_HEAD && (env.STUB_ERROR_STICKY || !out.includes('infra-retry')) ? 'examining the PATH directories took longer than 5s' : null,
        graders: [{ name: 'g', passed: q >= 1, scored: true }] })), ...(ablation ? { without: without(name) } : {}) } })),
  }));
  // Like claude: a run that ended in an error scores 0, so the call exits 1.
  process.exit(isHead && cases.includes(env.STUB_ERROR_HEAD) ? 1 : 0);
}
process.exit(0);
JS
chmod +x "$STUB"
export STUB_LOG MYSPEC_EVAL_CLAUDE="$STUB" MYSPEC_EVAL_PROBE_URL="file:///dev/null"
unset MYSPEC_EVALS_STRICT MYSPEC_SKIP_EVALS MYSPEC_EVALS_DRY_RUN MYSPEC_EVAL_THRESHOLD MYSPEC_EVAL_RESOLVE_MODELS \
  MYSPEC_EVAL_MAX_COST_USD MYSPEC_EVAL_CONCURRENCY
mkdir -p "$TMP/tmp"
export TMPDIR="$TMP/tmp"

# ------------------------------------------------------- synthetic repo
# v1.0.0 and v1.1.0: cases a-e, score 1 · HEAD: adds case f, score 1 until
# head_score sets another

REPO="$TMP/repo"
mkdir -p "$REPO"
cd "$REPO" || exit 1
git init -q -b main .
git config user.email t@t
git config user.name t
git config commit.gpgsign false
mkdir -p scripts/evals quality evals/_fixtures
cp "$SRC_ROOT"/scripts/evals/{run.sh,summary.mjs,compare.mjs,baseline.mjs,results.mjs,release-check.sh,workspaces.mjs} scripts/evals/
cp "$SRC_ROOT/evals/grants.txt" evals/
# set_config <gate> [gateModels JSON]: the repo's release-check.json with gate
# set and gateModels replaced, or dropped when no second argument is given.
# modelTags is dropped too, or set from $SET_MODEL_TAGS (JSON), and so are
# adaptiveModels, or set from $SET_ADAPTIVE (JSON), and lift ($SET_LIFT).
set_config() {
  node -e '
    const fs = require("fs");
    const c = JSON.parse(fs.readFileSync(process.argv[1], "utf8"));
    c.gate = process.argv[2] === "true";
    delete c.gateModels;
    delete c.modelTags;
    delete c.adaptiveModels;
    delete c.lift;
    if (process.env.SET_LIFT) c.lift = JSON.parse(process.env.SET_LIFT);
    if (process.env.SET_MODEL_TAGS) c.modelTags = JSON.parse(process.env.SET_MODEL_TAGS);
    if (process.env.SET_ADAPTIVE) c.adaptiveModels = JSON.parse(process.env.SET_ADAPTIVE);
    if (process.argv[3]) c.gateModels = JSON.parse(process.argv[3]);
    fs.writeFileSync(process.argv[4], JSON.stringify(c, null, 2) + "\n");
  ' "$SRC_ROOT/quality/release-check.json" "$1" "${2:-}" "$REPO/quality/release-check.json"
}
# The fixture starts report-only whatever the repo sets (gate on since #267); "gate on" below flips it.
set_config false
echo "lib" > evals/_fixtures/lib.sh
for c in a b c d e; do mkdir -p "evals/case-$c" && echo "prompt $c" > "evals/case-$c/prompt.md"; done
# #715: runs in a release check only when it changed since the previous tag.
mkdir -p evals/case-oc && printf -- '---\ntags: [skill:x, capability, on-change]\n---\n\nprompt oc\n' > evals/case-oc/prompt.md
echo 1 > STUB_SCORE
git add -A && git commit -qm v1.0.0 && git tag v1.0.0
echo "# v1.1" >> evals/case-a/prompt.md
git commit -qam v1.1.0 && git tag v1.1.0
mkdir -p evals/case-f && echo "prompt f" > evals/case-f/prompt.md
echo local/ > .gitignore
git add -A && git commit -qm head && git tag v1.2.0-rc.1   # never the previous release
touch STUB_HEAD
mkdir -p local && touch local/clutter
RC_SH="$REPO/scripts/evals/release-check.sh"
B11="$REPO/quality/baselines/v1.1.0.json"
B12="$REPO/quality/baselines/v1.2.0.json"
TREND="$REPO/quality/trend.jsonl"

rc_run() {  # rc_run <name> [args...]: runs release-check, output in $OUTPUT, exit in $RC
  local name="$1"; shift
  : > "$STUB_LOG"
  OUTPUT=$("$RC_SH" --out "$TMP/out-$name" "$@" 2>&1)
  RC=$?
  if [ -n "${SHOW_OUTPUT:-}" ]; then printf '%s\n' "$OUTPUT" >&2; fi
}
record() { "$RC_SH" --record "$TMP/out-$1" > "$TMP/record-$1.log" 2>&1; }
worktrees() { git -C "$REPO" worktree list | wc -l | tr -d ' '; }
leftovers() { find "$TMPDIR" -maxdepth 1 -name 'myspec-release-check.*' | wc -l | tr -d ' '; }
quality_state() { echo "$(sum "$B11") $(sum "$B12") $(sum "$TREND")"; }
head_score() { echo "$1" > "$REPO/STUB_SCORE"; }
prevs() { grep '^EVAL PREV' "$STUB_LOG" | awk '{print $4 ":" $5}' | tr '\n' ' '; }

if part 1; then
echo "# passed: HEAD runs once, the previous tag never"
rc_run first --version 1.2.0 --models sonnet --runs 2
expect_eq "exit 0" "$RC" 0
expect_has "no stored results: says so" "$OUTPUT" "no stored results of v1.1.0 to show next to these"
expect_eq "HEAD ran once, the previous tag not at all" "$(grep -c '^EVAL HEAD' "$STUB_LOG")|$(prevs)" "1|"
expect_eq "the verdict needs no stored results" "$(jf "$TMP/out-first/compare.json" '[d.verdict, d.old, d.models.sonnet.cases]')" '["passed",null,6]'
expect_has "verdict printed" "$OUTPUT" "release-check: verdict passed"
expect_eq "an on-change case unchanged since the previous tag does not run (#715)" "$(grep '^CASES' "$STUB_LOG" | grep -c case-oc)" 0
expect_has "and the run says so" "$OUTPUT" "on-change case(s) unchanged since v1.1.0: case-oc"
# #311: HEAD runs on a snapshot of the working tree, never the tree itself,
# without its gitignored files, and the snapshot is gone afterwards.
HEAD_DIR=$(grep '^EVAL HEAD' "$STUB_LOG" | head -1 | cut -d' ' -f3)
expect_eq "HEAD evaluates a snapshot, not the working tree" "$([ "$HEAD_DIR" != "$REPO" ] && [ -n "$HEAD_DIR" ] && echo snapshot)" "snapshot"
expect_eq "the snapshot leaves gitignored files out" "$(grep -c '^IGNORED' "$STUB_LOG")" "0"
expect_eq "the snapshot is removed after the run" "$([ -e "$HEAD_DIR" ] && echo left || echo gone)" "gone"
expect_has "spend line" "$OUTPUT" "estimated eval spend of this check: \$1.20 (head)"
expect_eq "nothing written to quality/ before the go decision" "$(quality_state)" "missing missing missing"
# #713: the baseline records where the plugin was loaded from. The expected
# value is computed, because this suite itself may run under Claude Code's
# temp dir.
LOC=$(node "$REPO/scripts/evals/baseline.mjs" location "$(cd "$TMPDIR" && pwd -P)")
expect_eq "the staged baseline records the plugin location (#713)" "$(jf "$TMP/out-first/staged/baselines/v1.2.0.json" d.plugin_location)" "$LOC"
expect_eq "the claude-tmp warning shows only for that location" \
  "$(grep -c "loaded from Claude Code's temp dir" <<< "$OUTPUT")" "$([ "$LOC" = claude-tmp ] && echo 1 || echo 0)"

record first
expect_eq "--record: exit 0" "$?" 0
expect_eq "--record copies the baseline and the trend line, and writes no older baseline" "$(quality_state | grep -o missing | wc -l | tr -d ' ') $(sum "$B11")" "1 missing"
expect_eq "HEAD baseline recorded" \
  "$(jf "$B12" '[d.version, d.source, d.claude_code, d.runs, d.models.sonnet.cases["case-a"].scores, Object.keys(d.evals)]')" \
  '["1.2.0","release","2.1.284",2,[1,1],["inputs","tiers"]]'
expect_eq "one trend line with the verdict and gate" "$(wc -l < "$TREND" | tr -d ' ') $(tail -1 "$TREND" | node -e 'const d=JSON.parse(require("fs").readFileSync(0,"utf8")); console.log(d.version, d.verdict, d.gate, d.vs)')" \
  "1 1.2.0 passed false null"
expect_has "--record names the commit to make" "$(cat "$TMP/record-first.log")" "chore(quality): record v1.2.0 eval baseline"
record first
expect_eq "re-recording the same version keeps one trend line" "$(wc -l < "$TREND" | tr -d ' ')" 1

echo "# stored results of the previous release stand next to HEAD's"
rc_run seed --version 1.1.0 --prev-tag v1.0.0 --models sonnet --runs 2
record seed
before=$(sum "$B11")
STUB_CC_VERSION=2.2.0 STUB_MODEL_REV_sonnet=b rc_run stored --version 1.2.0 --models sonnet --runs 2
expect_eq "exit 0, and no other Claude Code, model or judge re-runs the previous tag" "$RC|$(prevs)" "0|"
expect_eq "every case is paired with its stored score" "$(jf "$TMP/out-stored/compare.json" '[d.old, d.models.sonnet.n_paired, d.models.sonnet.mean_delta]')" \
  '[{"label":"v1.1.0","claude_code":"2.1.284"},6,0]'
expect_has "a changed model is named" "$OUTPUT" "MODEL sonnet stub-sonnet-a -> stub-sonnet-b"
echo "prompt b, reworded" > "$REPO/evals/case-b/prompt.md"
rc_run casechg --version 1.2.0 --models sonnet --runs 2
expect_eq "nor does a changed case" "$RC|$(prevs)" "0|"
record casechg
expect_eq "the stored previous baseline is byte-identical after --record" "$(sum "$B11")" "$before"
expect_eq "no worktree was created" "$(worktrees) $(leftovers)" "1 0"

echo "# --head-results: judge an earlier HEAD run, spend nothing"
rc_run headres --version 1.2.0 --models sonnet --runs 2 --head-results "$TMP/out-stored/head"
expect_eq "no eval ran at all" "$RC $(grep -c '^EVAL' "$STUB_LOG")" "0 0"
cp -R "$TMP/out-stored/head" "$TMP/head-ctmp" && echo /private/tmp/claude-1/x/myspec-eval-plugin.AB > "$TMP/head-ctmp/plugin-dir"
rc_run headres-ctmp --version 1.2.0 --models sonnet --runs 2 --head-results "$TMP/head-ctmp"
expect_eq "HEAD's location comes from its results, not this shell (#713)" \
  "$RC $(jf "$TMP/out-headres-ctmp/staged/baselines/v1.2.0.json" d.plugin_location)" "0 claude-tmp"
expect_has "and is warned about" "$OUTPUT" "loaded from Claude Code's temp dir"

rc_run allcases --version 1.2.0 --models sonnet --runs 2 --all-cases
expect_eq "--all-cases: HEAD runs the unchanged capability case too" "$RC $(grep '^CASES HEAD' "$STUB_LOG" | grep -c case-oc)" "0 1"
expect_has "the ceiling is at least 20 USD" "$OUTPUT" "ceiling \$20 per run.sh call"
mkdir -p "$TMP/aside" && cp "$B11" "$TMP/aside/"
node -e 'const fs = require("fs"); const d = JSON.parse(fs.readFileSync(process.argv[1], "utf8")); d.models.sonnet.cases["case-a"].cost_usd = 30; fs.writeFileSync(process.argv[1], JSON.stringify(d));' "$B11"
mv "$B12" "$TMP/aside/"
rc_run ceiling --version 1.2.0 --models sonnet --runs 2
expect_has "and grows with the recorded cost (#927)" "$OUTPUT" "ceiling \$46 per run.sh call"
MYSPEC_EVAL_MAX_COST_USD=5 rc_run ceilingset --version 1.2.0 --models sonnet --runs 2
expect_eq "a ceiling the caller set is kept" "$(grep -c 'per run.sh call' <<< "$OUTPUT")" 0
mv "$TMP/aside"/*.json "$REPO/quality/baselines/"
# v1.1.0 skipped its check, so HEAD selects from v1.0.0 and compares with it.
cp "$TREND" "$TMP/trend.keep"
printf '%s\n' '{"version":"1.0.0"}' '{"version":"1.1.0","skipped":"no time"}' > "$TREND"
cp "$B11" "$REPO/quality/baselines/v1.0.0.json"
rc_run skipped --version 1.2.0 --models sonnet --runs 2
expect_has "a previous release without its own check: the last measured one" "$OUTPUT" "v1.1.0 ran no check of its own; comparing with v1.0.0"
expect_eq "its scores are the ones shown" "$(jf "$TMP/out-skipped/compare.json" d.old.label)" v1.0.0
rm "$REPO/quality/baselines/v1.0.0.json"; mv "$TMP/trend.keep" "$TREND"
fi  # part 1

if part 2; then
echo "# model ids"
rc_run judgeonly --version 1.2.0 --models haiku --runs 2
expect_eq "judge alias not among --models: probed on its own, recorded in the staged baseline" \
  "$(grep -c '^PROBE sonnet' "$STUB_LOG") $(jf "$TMP/out-judgeonly/staged/baselines/v1.2.0.json" 'd.judge_model_id')" "1 stub-sonnet-a"
STUB_PROBE_FAIL=1 rc_run noprobe --version 1.2.0 --models sonnet --runs 2
expect_eq "a failed probe does not stop the check; the baseline records why, never a null id" \
  "$RC $(jf "$TMP/out-noprobe/staged/baselines/v1.2.0.json" '["model_id" in d.models.sonnet, d.models.sonnet.model_id_unresolved.startsWith("probe failed")]')" '0 [false,true]'
MYSPEC_EVAL_RESOLVE_MODELS=0 rc_run probeoff --version 1.2.0 --models sonnet --runs 2
expect_eq "MYSPEC_EVAL_RESOLVE_MODELS=0: no probe" "$RC $(grep -c '^PROBE' "$STUB_LOG")" "0 0"

echo "# failed: the failed cases run on the previous tag"
head_score 0.5
rc_run failed --version 1.2.0 --models sonnet --runs 2
expect_eq "gate off: exit 0" "$RC $(jf "$TMP/out-failed/compare.json" d.verdict)" "0 failed"
expect_has "report-only message" "$OUTPUT" "FAILED; report-only"
expect_eq "each failed case ran 3 times on the previous tag, with HEAD's evals/ (case-f)" \
  "$(grep '^RUNS PREV' "$STUB_LOG" | cut -d' ' -f3- | sort | tr '\n' '|')" \
  "sonnet case-a 3|sonnet case-b 3|sonnet case-c 3|sonnet case-d 3|sonnet case-e 3|sonnet case-f 3|"
expect_has "a case that passes there is this release's" "$OUTPUT" "sonnet case-a: passes 3 of 3 on v1.1.0: look at what this release changed"
expect_eq "the worktree is gone afterwards" "$(worktrees) $(leftovers)" "1 0"
expect_has "spend line covers both runs" "$OUTPUT" "estimated eval spend of this check: \$3.00 (head prev)"
expect_eq "only HEAD's baseline is staged" "$(cd "$TMP/out-failed/staged/baselines" && echo *)" "v1.2.0.json"
STUB_SCAFFOLD_FAIL_PREV=case-f rc_run newscaffold --version 1.2.0 --models sonnet --runs 2
expect_has "a case whose fixture cannot be built there is named" "$OUTPUT" "sonnet case-f: did not run on v1.1.0"
expect_has "and the others are still explained" "$OUTPUT" "sonnet case-a: passes 3 of 3 on v1.1.0"
# A previous tag that scores 0.5 too: the plugin did not break these cases.
(cd "$REPO" && git commit -qam "score 0.5" && git tag v1.1.5)
rc_run bothfail --version 1.2.0 --models sonnet --runs 2
expect_has "a case that fails there too is not the plugin change's" "$OUTPUT" "sonnet case-a: fails 3 of 3 on v1.1.5 too: not the plugin change"
git -C "$REPO" tag -d v1.1.5 > /dev/null
STUB_FAIL_PREV=1 rc_run failprev --version 1.2.0 --models sonnet --runs 2
expect_eq "the previous tag cannot run: a warning, the verdict stands" "$RC $(jf "$TMP/out-failprev/compare.json" d.verdict) $(worktrees) $(leftovers)" "0 failed 1 0"
expect_has "and says so" "$OUTPUT" "warning: cannot run the failed cases on v1.1.0; the verdict stands"
expect_eq "without a stack trace" "$(grep 'throw new Error' <<< "$OUTPUT")" ""

echo "# gate on"
set_config true
before=$(quality_state)
rc_run gate --version 1.2.0 --models sonnet,haiku --runs 2
expect_eq "failed with the gate on: exit 1" "$RC" 1
expect_has "blocking message" "$OUTPUT" "FAILED and the gate is on"
expect_eq "quality/ untouched on a blocked release" "$(quality_state)" "$before"
echo "# gateModels: only the listed models get a verdict"
echo 1 > "$REPO/STUB_SCORE_sonnet"
rc_run gate-nokey-haiku --version 1.2.0 --models sonnet,haiku --runs 2
expect_eq "no gateModels key, only haiku fails: every model gates, exit 1" \
  "$RC $(jf "$TMP/out-gate-nokey-haiku/compare.json" '[d.models.sonnet.verdict, d.models.haiku.verdict]')" '1 ["passed","failed"]'
expect_eq "and only haiku runs on the previous tag" "$(grep '^RUNS PREV' "$STUB_LOG" | cut -d' ' -f3 | sort -u)" haiku
set_config true '["sonnet"]'
rc_run gate-sonnet-haiku --version 1.2.0 --models sonnet,haiku --runs 2
expect_eq "gateModels [sonnet], only haiku fails: exit 0, haiku report-only, nothing explained" \
  "$RC $(jf "$TMP/out-gate-sonnet-haiku/compare.json" '[d.verdict, d.models.haiku.verdict]')|$(prevs)" '0 ["passed","report-only"]|'
expect_has "the header names the gating models" "$OUTPUT" "gate=on (sonnet)"
expect_eq "both models still ran and are staged" \
  "$(jf "$TMP/out-gate-sonnet-haiku/staged/baselines/v1.2.0.json" 'Object.keys(d.models).sort()')" '["haiku","sonnet"]'
rm "$REPO/STUB_SCORE_sonnet"
echo 1 > "$REPO/STUB_SCORE_haiku"
rc_run gate-sonnet-sonnet --version 1.2.0 --models sonnet,haiku --runs 2
expect_eq "gateModels [sonnet], sonnet fails: exit 1" "$RC" 1
rm "$REPO/STUB_SCORE_haiku"
set_config true '"sonnet"'
rc_run gate-badkey --version 1.2.0 --models sonnet --runs 2
expect_eq "gateModels not an array: exit 2 before any eval" "$RC $(grep -c '^EVAL' "$STUB_LOG")" "2 0"
echo "# gateModels that would gate nothing: exit 2 before any eval"
set_config true '["sonnet"]'
rc_run gate-notrun --version 1.2.0 --models haiku --runs 2
expect_eq "gateModels [sonnet] with --models haiku: exit 2, no eval" "$RC $(grep -c '^EVAL' "$STUB_LOG")" "2 0"
expect_has "names the model that would not run" "$OUTPUT" "gateModels lists sonnet, which --models (haiku) does not run"
set_config true '["Sonnet"]'
rc_run gate-case --version 1.2.0 --models sonnet,haiku --runs 2
expect_eq "gateModels [Sonnet] (case typo): exit 2, no eval" "$RC $(grep -c '^EVAL' "$STUB_LOG")" "2 0"
expect_has "names the typo" "$OUTPUT" "gateModels lists Sonnet, which --models (sonnet,haiku) does not run"
set_config true '[]'
rc_run gate-empty --version 1.2.0 --models sonnet,haiku --runs 2
expect_eq "gateModels []: exit 2, no eval" "$RC $(grep -c '^EVAL' "$STUB_LOG")" "2 0"
expect_has "says the list is empty" "$OUTPUT" "gateModels is empty"
set_config true '["sonnet"]'
rc_run gate-notheld --version 1.2.0 --models sonnet,haiku --runs 2 --head-results "$TMP/out-judgeonly/head"
expect_eq "gateModels [sonnet] but the results hold no sonnet: exit 2" \
  "$RC $(jf "$TMP/out-gate-notheld/compare.json" 'Object.keys(d.models)')" '2 ["haiku"]'
expect_has "names the missing model" "$OUTPUT" "gateModels lists sonnet, which the results (haiku) does not hold"
set_config true
rc_run gate-partial --version 1.2.0 --models sonnet --runs 2 --case 'case-[a-e]'
expect_eq "a --case run never exits 1, even failed with the gate on, and explains nothing" "$RC|$(prevs)" "0|"
expect_has "and says so" "$OUTPUT" "FAILED on a partial run (--case); never a gate"
record gate-partial
expect_eq "--record refuses a partial run: exit 2" "$? $(quality_state)" "2 $before"
rc_run gate-small --version 1.2.0 --models sonnet --runs 2 --case 'case-[ab]'
expect_eq "2 cases: insufficient-data, exit 0" "$RC $(jf "$TMP/out-gate-small/compare.json" d.verdict)" "0 insufficient-data"
set_config false

echo "# failures: exit 2, worktree removed"
rm -rf "$REPO/quality/baselines" "$TREND"
STUB_FAIL_HEAD=1 rc_run failhead --version 1.2.0 --models sonnet --runs 1
expect_eq "HEAD eval failure: exit 2, nothing staged, previous tag never runs" \
  "$RC $(grep -c '^EVAL PREV' "$STUB_LOG") $([ -e "$TMP/out-failhead/staged" ] && echo staged || echo none)" "2 0 none"

# interrupt <name> <env assignment>: TERM release-check while the stub sleeps 30 s.
interrupt() {
  : > "$STUB_LOG"; rm -f "$STUB_LOG.started"
  env "$2" "$RC_SH" --out "$TMP/out-$1" --version 1.2.0 --models sonnet --runs 1 > "$TMP/$1.log" 2>&1 &
  local pid=$! t0 t1 stub_pid
  for _ in $(seq 1 150); do [ -f "$STUB_LOG.started" ] && break; perl -e 'select(undef,undef,undef,0.1)'; done
  stub_pid=$(cut -d' ' -f1 "$STUB_LOG.started" 2>/dev/null)
  t0=$(date +%s)
  kill -TERM "$pid" 2>/dev/null
  wait "$pid"
  RC=$?
  t1=$(date +%s)
  ELAPSED=$((t1 - t0))
  STUB_ALIVE=$(kill -0 "${stub_pid:-999999}" 2>/dev/null && echo alive || echo dead)
}
interrupt term-head STUB_SLEEP_HEAD=30
expect_eq "TERM during HEAD's run: exit 2 within 2 s, the eval killed" "$RC $([ "$ELAPSED" -le 2 ] && echo fast || echo "slow:${ELAPSED}s") $STUB_ALIVE" "2 fast dead"
interrupt term-prev STUB_SLEEP_PREV=30
expect_eq "TERM during the previous tag's run: exit 2 within 2 s, eval killed, worktree removed" \
  "$RC $([ "$ELAPSED" -le 2 ] && echo fast || echo "slow:${ELAPSED}s") $STUB_ALIVE $(worktrees) $(leftovers)" "2 fast dead 1 0"

head_score 1
fi  # part 2

if part 3; then
echo "# release suite: per-case runs, modelTags, workspaces, project instructions (#310)"
rm -rf "$REPO/quality/baselines" "$TREND"
cd "$REPO" || exit 1
printf -- '---\ntags: [trigger, regression]\n---\nprompt a\n' > evals/case-a/prompt.md
printf -- '---\ntags: [near-miss, regression]\n---\nprompt b\n' > evals/case-b/prompt.md
printf -- '---\ntags: [planted-flaw, capability]\nruns: 1\n---\nprompt c\n' > evals/case-c/prompt.md
printf -- '---\ntags: [artifact-contract, regression]\n---\nprompt d\n' > evals/case-d/prompt.md
printf -- '---\ntags: [trigger, capability]\nruns: 1\n---\nprompt e\n' > evals/case-e/prompt.md
printf -- '---\ntags: [trigger, regression]\n---\nprompt f\n' > evals/case-f/prompt.md
# Fixtures: case-c and case-d build a workspace through lib.sh; case-e carries
# a generated project-instructions block.
printf 'ws() { echo base > ws.txt; }\n' > evals/_fixtures/lib.sh
for c in c d; do
  printf 'context:\n  scaffold_script: fixture.sh\n' > "evals/case-$c/case.yaml"
  # shellcheck disable=SC2016 # the fixture script expands it, not this one
  printf '. "$(dirname "${BASH_SOURCE[0]}")/../_fixtures/lib.sh"\nws %s\n' "$c" > "evals/case-$c/fixture.sh"
done
block() { printf 'name: case-e\n\n# BEGIN project-instructions: generated by evals/_fixtures/project-instructions.sh, do not edit\nexecution:\n  append_system_prompt: |-\n    %s\n# END project-instructions\n' "$1" > evals/case-e/case.yaml; }
block "rules v1"
git add -A && git commit -qm "release suite fixtures"
SET_MODEL_TAGS='{"haiku": ["trigger", "near-miss"]}' set_config true '["sonnet"]'
rc_run default --version 1.2.0
expect_eq "default models: sonnet only" "$RC $(grep '^EVAL' "$STUB_LOG" | awk '{print $2 ":" $4}' | tr '\n' ' ')" "0 HEAD:sonnet "
expect_eq "4 regression cases: capability cases stay out of the verdict" \
  "$(jf "$TMP/out-default/compare.json" '[d.verdict, d.models.sonnet.cases, d.models.sonnet.rows.filter((r) => r.report_only).map((r) => r.name).join(" ")]')" \
  '["insufficient-data",4,"case-c case-e"]'
rc_run suite1 --version 1.2.0 --models sonnet,haiku
H="$TMP/out-suite1/staged/baselines/v1.2.0.json"
expect_eq "no --runs: no --runs flag reaches run.sh or claude" "$(grep -c -- '--runs' "$STUB_LOG")" 0
expect_eq "each case runs its own count: capability cases once, the rest 3 times" \
  "$(jf "$H" 'Object.entries(d.models.sonnet.cases).map(([c, v]) => c.slice(5) + v.scores.length).join(" ")')" "a3 b3 c1 d3 e1 f3"
expect_has "haiku gets the modelTags filter as --tag flags" "$(cat "$STUB_LOG")" "TAGS haiku trigger,near-miss"
expect_eq "sonnet runs unfiltered" "$(grep -c '^TAGS sonnet' "$STUB_LOG")" 0
expect_eq "haiku ran only the trigger and near-miss cases" "$(jf "$H" 'Object.keys(d.models.haiku.cases).join(" ")')" "case-a case-b case-e case-f"
expect_eq "the baseline records tiers" "$(jf "$H" '[d.evals.tiers["case-c"], d.evals.tiers["case-d"]]')" '["capability","regression"]'

echo "# adaptiveModels: once, then twice more for a failed regression case"
SET_ADAPTIVE='["sonnet"]' SET_MODEL_TAGS='{"haiku": ["trigger", "near-miss"]}' set_config true '["sonnet"]'
head_score 0.5
rc_run adaptive --version 1.2.0 --models sonnet,haiku
HA="$TMP/out-adaptive/staged/baselines/v1.2.0.json"
expect_eq "every run fails: regression cases end with 3 runs, capability cases with 1" \
  "$(jf "$HA" 'Object.entries(d.models.sonnet.cases).map(([c, v]) => c.slice(5) + v.scores.length).join(" ")')" "a3 b3 c1 d3 e1 f3"
expect_eq "sonnet: one first pass at --runs 1, then one --runs 2 retry per failed regression case" \
  "$(grep '^RUNS HEAD sonnet' "$STUB_LOG" | cut -d' ' -f4,5 | sort | tr '\n' ' ')" "- 1 case-a 2 case-b 2 case-d 2 case-f 2 "
expect_eq "haiku is not adaptive: its cases keep their own run counts" "$(grep '^RUNS HEAD haiku' "$STUB_LOG" | cut -d' ' -f5 | sort -u)" "own"
expect_has "the retries are announced" "$OUTPUT" "sonnet: retrying 4 failed regression case(s)"
rc_run adaptive-runs --version 1.2.0 --models sonnet --runs 2
expect_eq "--runs N switches adaptive runs off" "$(grep '^RUNS HEAD' "$STUB_LOG" | cut -d' ' -f5 | sort -u)" "2"
head_score 1
SET_MODEL_TAGS='{"haiku": ["trigger", "near-miss"]}' set_config true '["sonnet"]'

echo "# a fixture change selects a capability case only when its workspace changed"
base=$(git rev-parse HEAD)
# As lib.sh copies the plugin's version into each workspace, so every release
# changes the stored hashes.
printf 'ws() { cat "$(dirname "${BASH_SOURCE[0]}")/../../VERSION" > ws.txt; }\n' > evals/_fixtures/lib.sh
echo 1 > VERSION
cp evals/case-c/case.yaml evals/case-e/case.yaml
sed 's/ws c/ws e/' evals/case-c/fixture.sh > evals/case-e/fixture.sh
git add evals VERSION && git commit -qm "previous release" && git tag v1.1.9
echo 2 > VERSION
printf 'ws() { cat "$(dirname "${BASH_SOURCE[0]}")/../../VERSION" > ws.txt; [ "$1" != c ] || echo extra > c.txt; }\n' > evals/_fixtures/lib.sh
git commit -qam "fixtures: only the workspace of case-c changes"
rc_run samews --version 1.2.0 --models sonnet
expect_eq "HEAD runs case-c, whose workspace changed, and not case-e" "$RC $(grep '^CASES HEAD' "$STUB_LOG" | head -1)" "0 CASES HEAD case-a,case-b,case-c,case-d,case-f"
expect_has "and the check says how many keep their workspace" "$OUTPUT" "case(s) keep the same workspace and are not selected by it"
expect_eq "no temporary copy is left" "$(worktrees) $(leftovers)" "1 0"
# Changes inside .git only: a config key, a hook, an exclude line. The same
# config written another way is no change.
prev_lib='ws() { git init -q .; git config user.name X; }'
for t in 'config:git init -q .; git config user.name X; git config core.hooksPath h' \
    'hook:git init -q .; git config user.name X; mkdir -p .git/hooks; echo exit 1 > .git/hooks/pre-commit' \
    'exclude:git init -q .; git config user.name X; mkdir -p .git/info; echo skip >> .git/info/exclude' \
    'same:git init -q .; printf "[user]\n  name = X\n" >> .git/config'; do
  printf '%s\n' "$prev_lib" > evals/_fixtures/lib.sh
  git commit -qam "previous fixtures" && git tag -f v1.1.9 >/dev/null
  printf 'ws() { %s; }\n' "${t#*:}" > evals/_fixtures/lib.sh
  git commit -qam "fixtures: ${t%%:*}"
  rc_run "gitsetup-${t%%:*}" --version 1.2.0 --models sonnet
  want="case-a,case-b,case-c,case-d,case-e,case-f"; [ "${t%%:*}" = same ] && want="case-a,case-b,case-d,case-f"
  expect_eq "git setup, ${t%%:*}: selects the capability cases only when it changed" "$(grep '^CASES HEAD' "$STUB_LOG" | head -1)" "CASES HEAD $want"
done
git rm -rq --cached evals/_fixtures && git commit -qm "no fixtures" && git tag -f v1.1.9 >/dev/null && git add evals && git commit -qm "fixtures back"
rc_run samews-none --version 1.2.0 --models sonnet
expect_has "the old fixtures cannot be read: a warning" "$OUTPUT" "warning: cannot build the workspaces of v1.1.9's fixtures"
expect_has "and every case naming the changed fixture runs" "$(grep '^CASES HEAD' "$STUB_LOG")" "case-c,case-d,case-e"
git tag -d v1.1.9 >/dev/null && git reset -q --hard "$base"

set_config false
SET_MODEL_TAGS='{"haiku": "trigger"}' set_config true
rc_run badtags --version 1.2.0 --models sonnet,haiku
expect_eq "modelTags not a map of tag lists: exit 2 before any eval" "$RC $(grep -c '^EVAL' "$STUB_LOG")" "2 0"
set_config false

export STUB_ERROR_HEAD=case-c
echo "# runs that ended in an error are run once more"
rc_run infra-once --version 1.2.0 --models sonnet --runs 2
expect_eq "one errored run, replaced by its retry: a verdict, exit 0" "$RC" 0
expect_has "the retry is announced" "$OUTPUT" "retrying 1 case(s) with runs that ended in an error: case-c"
expect_eq "the retry runs the errored case once" "$(grep '^RUNS HEAD sonnet case-c' "$STUB_LOG")" "RUNS HEAD sonnet case-c 1"
expect_eq "the staged baseline keeps the requested run count for the case" "$(jf "$TMP/out-infra-once/staged/baselines/v1.2.0.json" 'd.models.sonnet.cases["case-c"].scores.length')" 2
STUB_ERROR_STICKY=1 rc_run infra-sticky --version 1.2.0 --models sonnet --runs 2
expect_eq "a retry that errors again: no verdict, exit 2" "$RC" 2
expect_eq "a case that never errors is not retried" "$(grep -c '^RUNS HEAD sonnet case-a' "$STUB_LOG")" 0
(cd "$REPO" && MYSPEC_EVALS_STRICT=1 MYSPEC_EVAL_THRESHOLD=0.5 scripts/evals/run.sh --mode full --models sonnet --runs 2 --case case-c --out "$TMP/out-strict" > "$TMP/strict.log" 2>&1)
expect_eq "strict run.sh: an error its retry replaced is not below threshold, exit 0" "$?" 0
unset STUB_ERROR_HEAD

echo "# --case with an extglob alternation runs each matched case by name"
rc_run case-alt --version 1.2.0 --models sonnet --runs 1 --case '@(case-a|case-f)'
expect_eq "--case @(a|b): exit 0" "$RC" 0
expect_eq "each matched case ran on its own, nothing else" "$(grep '^EVAL HEAD' "$STUB_LOG" | awk '{print $5}' | sort | tr '\n' ' ')" "case-a case-f "
fi  # part 3

if part 4; then
echo "# with/without lift (#589)"
# case-b and case-d carry the lift tag. Without the plugin case-b scores as
# well as HEAD (1, no lift) and case-d scores 0 (lift +1).
for c in b d; do printf -- '---\ntags: [quality]\n---\nprompt %s\n' "$c" > "evals/case-$c/prompt.md"; done
git commit -qam "tag two cases for the lift"
echo 1 > STUB_SCORE_WITHOUT_case-b
rc_run seedlift --version 1.1.0 --prev-tag v1.0.0 --models sonnet
record seedlift
SET_LIFT='{"models": ["sonnet"], "tags": ["quality"], "runs": 2}' set_config false
L12="$TMP/out-lift1/staged/baselines/v1.2.0.json"
rc_run lift1 --version 1.2.0 --models sonnet,haiku
expect_eq "lift: exit 0" "$RC" 0
expect_has "no lift in the previous baseline: measure it" "$OUTPUT" "lift RUN sonnet the previous baseline has no sonnet lift"
expect_eq "one with/without run, sonnet only, on the tagged cases, the configured runs" "$(grep '^ABLATION' "$STUB_LOG")" "ABLATION sonnet - 2 quality"
expect_eq "per-case lift stored in the staged baseline" \
  "$(jf "$L12" '[d.lift.sonnet.model_id, d.lift.sonnet.measured_on, d.lift.sonnet.cases["case-b"].lift, d.lift.sonnet.cases["case-d"].lift, d.lift.sonnet.cases["case-d"].without]')" \
  '["stub-sonnet-a","1.2.0",0,1,[0,0]]'
expect_eq "only the tagged cases have a lift" "$(jf "$L12" 'Object.keys(d.lift.sonnet.cases)')" '["case-b","case-d"]'
expect_has "a case with no lift is reported" "$OUTPUT" "No lift on sonnet: case-b."
expect_has "the run's cost is reported" "$OUTPUT" "With/without run cost: \$0.60"
expect_eq "the main suite still ran without the no-plugin arm" "$(grep -c '^EVAL HEAD' "$STUB_LOG") $(grep -c '^ABLATION' "$STUB_LOG")" "3 1"

# The previous baseline gets a lift measured on the same model.
node "$REPO/scripts/evals/baseline.mjs" lift "$B11" --results "$TMP/out-lift1/lift" --evals-dir "$REPO/evals" --tags quality --runs 2 > /dev/null
rc_run lift2 --version 1.2.0 --models sonnet
expect_has "same model as the stored lift: carry it" "$OUTPUT" "lift CARRY sonnet same model stub-sonnet-a, lift measured on v1.1.0"
expect_eq "carried: no with/without run" "$(grep -c '^ABLATION' "$STUB_LOG")" 0
expect_eq "carried: the staged baseline keeps where it was measured" "$(jf "$TMP/out-lift2/staged/baselines/v1.2.0.json" 'd.lift.sonnet.measured_on')" "1.1.0"
expect_has "carried: the report says so" "$OUTPUT" "carried from v1.1.0: same model, not measured again"

STUB_MODEL_REV_sonnet=b rc_run lift3 --version 1.2.0 --models sonnet
expect_has "model changed: measure again" "$OUTPUT" "lift RUN sonnet model changed: stub-sonnet-a -> stub-sonnet-b"
expect_eq "model changed: one with/without run" "$(grep -c '^ABLATION' "$STUB_LOG")" 1

rc_run lift4 --version 1.2.0 --models sonnet --lift never
expect_eq "--lift never: no run, no lift" "$(grep -c '^ABLATION' "$STUB_LOG") $(jf "$TMP/out-lift4/staged/baselines/v1.2.0.json" '"lift" in d')" "0 false"
rc_run lift5 --version 1.2.0 --models sonnet --lift always
expect_eq "--lift always: measured even on the same model" "$(grep -c '^ABLATION' "$STUB_LOG") $(jf "$TMP/out-lift5/staged/baselines/v1.2.0.json" 'd.lift.sonnet.measured_on')" "1 1.2.0"
STUB_FAIL_ABLATION=1 rc_run lift6 --version 1.2.0 --models sonnet --lift always
expect_eq "a failed with/without run: a warning, not an exit 2" "$RC" 0
expect_has "a failed with/without run: says so" "$OUTPUT" "WARNING: the with/without run failed"
expect_eq "a failed with/without run: no lift recorded" "$(jf "$TMP/out-lift6/staged/baselines/v1.2.0.json" '"lift" in d')" false
# Review of #647.
rc_run lift9 --version 1.2.0 --models haiku
expect_has "a lift model the check does not run is carried" "$OUTPUT" "lift CARRY sonnet not in --models"
expect_eq "and never measured" "$(grep -c '^ABLATION' "$STUB_LOG") $(jf "$TMP/out-lift9/staged/baselines/v1.2.0.json" 'd.lift.sonnet.measured_on')" "0 1.1.0"
STUB_PARTIAL_ABLATION=1 rc_run lift10 --version 1.2.0 --models sonnet --lift always
expect_eq "a partial with/without result: no exit 2, no lift" "$RC $(jf "$TMP/out-lift10/staged/baselines/v1.2.0.json" '"lift" in d')" "0 false"
rc_run lift11 --version 1.2.0 --models sonnet --lift always
rc_run lift11 --version 1.2.0 --models sonnet --lift always --case case-a
expect_has "an earlier lift dir under the same --out is not reused" "$OUTPUT" "no selected case is tagged quality; no lift measured"
expect_eq "and no lift is recorded from it" "$(jf "$TMP/out-lift11/staged/baselines/v1.2.0.json" '"lift" in d')" false
SET_LIFT='{"models": ["sonnet"], "tags": ["quality"], "runs": 3}' set_config false
rc_run lift12 --version 1.2.0 --models sonnet
expect_has "lift settings changed: measure again" "$OUTPUT" "lift RUN sonnet the lift cases, their inputs or the lift settings changed since v1.1.0"
SET_LIFT='{"models": ["sonnet"], "tags": ["quality"], "runs": 2}' set_config false
printf -- '---\ntags: [quality]\n---\nprompt c\n' > evals/case-c/prompt.md
git commit -qam "a third lift case"
rc_run lift13 --version 1.2.0 --models sonnet
expect_has "a new lift case: measure again" "$OUTPUT" "lift RUN sonnet the lift cases, their inputs or the lift settings changed"
SET_LIFT='{"models": ["vendor:x"], "tags": ["quality"]}' set_config false
rc_run lift14 --version 1.2.0 --models sonnet
expect_eq "a lift model run.sh would refuse: exit 2 before any eval" "$RC $(grep -c '^EVAL' "$STUB_LOG")" "2 0"
SET_LIFT='{"models": ["sonnet"], "tags": ["quality"], "runs": 2}' set_config false
rc_run lift7 --version 1.2.0 --models sonnet --lift sometimes
expect_eq "bad --lift: exit 2" "$RC" 2
SET_LIFT='{"models": ["sonnet"], "tags": []}' set_config false
rc_run lift8 --version 1.2.0 --models sonnet
expect_eq "lift without tags: exit 2 before any eval" "$RC $(grep -c '^EVAL' "$STUB_LOG")" "2 0"
set_config false
rm -f STUB_SCORE_WITHOUT_case-b

echo "# skip and bad arguments"
rc_run skip --version 1.2.0 --skip "usage limit hit"
expect_eq "skip: exit 0, no eval" "$RC $(grep -c '^EVAL' "$STUB_LOG")" "0 0"
expect_eq "skip line recorded" "$(tail -1 "$TREND" | node -e 'const d=JSON.parse(require("fs").readFileSync(0,"utf8")); console.log(d.version + "|" + d.skipped)')" "1.2.0|usage limit hit"
rc_run noversion --models sonnet
expect_eq "missing --version: exit 2" "$RC" 2
rc_run badtag --version 1.2.0 --prev-tag v9.9.9
expect_eq "unknown --prev-tag: exit 2" "$RC" 2
rc_run noskipreason --version 1.2.0 --skip ""
expect_eq "--skip without a reason: exit 2" "$RC" 2
"$RC_SH" --record "$TMP/nowhere" > /dev/null 2>&1
expect_eq "--record with nothing staged: exit 2" "$?" 2
fi  # part 4


echo
echo "eval-release-check: $pass passed, $fail failed"
[ "$fail" = 0 ]
