#!/usr/bin/env bash
# Deterministic tests for scripts/evals/release-check.sh: baseline reuse, the
# previous-tag rerun in a temporary worktree (whole suite or changed cases),
# staging and --record, cleanup, interrupts, the gate and exit codes.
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
# v1.0.0 and v1.1.0: cases a-e, score 1 · HEAD: adds case f, score 0.5

REPO="$TMP/repo"
mkdir -p "$REPO"
cd "$REPO" || exit 1
git init -q -b main .
git config user.email t@t
git config user.name t
git config commit.gpgsign false
mkdir -p scripts/evals quality evals/_fixtures
cp "$SRC_ROOT"/scripts/evals/{run.sh,summary.mjs,compare.mjs,baseline.mjs,results.mjs,release-check.sh,workspaces.mjs} scripts/evals/
cp -R "$SRC_ROOT/scripts/evals/fixed-clock" scripts/evals/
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
echo 0.5 > STUB_SCORE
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
prevs() { grep '^EVAL PREV' "$STUB_LOG" | awk '{print $4 ":" $5}' | tr '\n' ' '; }

echo "# no stored baseline: re-run the previous tag in a worktree"
rc_run first --version 1.2.0 --models sonnet --runs 2
expect_eq "exit 0: regressed but the gate is off" "$RC" 0
expect_has "reason for the rerun is printed" "$OUTPUT" "baseline RERUN sonnet no stored baseline (v1.1.0.json)"
expect_eq "HEAD ran once, the previous tag's whole suite once" "$(grep -c '^EVAL HEAD' "$STUB_LOG") $(prevs)" "1 sonnet:- "
expect_eq "an on-change case unchanged since the previous tag runs on neither side (#715)" \
  "$(grep '^CASES' "$STUB_LOG" | grep -c case-oc)" 0
expect_has "and the HEAD run says so" "$OUTPUT" "on-change case(s) unchanged since v1.1.0: case-oc"
# #311: HEAD runs on a snapshot of the working tree, never the tree itself,
# without its gitignored files, and the snapshot is gone afterwards.
HEAD_DIR=$(grep '^EVAL HEAD' "$STUB_LOG" | head -1 | cut -d' ' -f3)
expect_eq "HEAD evaluates a snapshot, not the working tree" "$([ "$HEAD_DIR" != "$REPO" ] && [ -n "$HEAD_DIR" ] && echo snapshot)" "snapshot"
expect_eq "the snapshot leaves gitignored files out" "$(grep -c '^IGNORED' "$STUB_LOG")" "0"
expect_eq "the snapshot is removed after the run" "$([ -e "$HEAD_DIR" ] && echo left || echo gone)" "gone"
PREV_DIR=$(sed -n 's/^EVAL PREV \([^ ]*\) .*/\1/p' "$STUB_LOG")
# Skipped cases (#715) make run.sh copy the worktree; the PREV label shows
# the copy holds no HEAD files (STUB_HEAD).
expect_has "previous tag ran from a copy of its temporary worktree" "$PREV_DIR" "myspec-eval-plugin."
expect_eq "that copy is removed after the run" "$([ -e "$PREV_DIR" ] && echo left || echo gone)" "gone"
expect_eq "the worktree is gone afterwards" "$([ -e "$PREV_DIR" ] && echo present || echo gone) $(worktrees) $(leftovers)" "gone 1 0"
expect_has "report shows the regression" "$OUTPUT" "Verdict: regressed"
expect_has "report-only message" "$OUTPUT" "REGRESSED; report-only"
expect_has "spend line covers both runs" "$OUTPUT" "estimated eval spend of this check: \$2.40 (head prev)"
expect_eq "nothing written to quality/ before the go decision" "$(quality_state)" "missing missing missing"
S="$TMP/out-first/staged"
expect_eq "HEAD's evals/ were copied in: the previous run saw case-f" \
  "$(jf "$S/baselines/v1.1.0.json" 'Object.keys(d.models.sonnet.cases)')" '["case-a","case-b","case-c","case-d","case-e","case-f"]'
expect_eq "rerun baseline staged for the previous tag" \
  "$(jf "$S/baselines/v1.1.0.json" '[d.source, d.tag, d.models.sonnet.model_id, d.models.sonnet.cases["case-a"].scores, Object.keys(d.evals.cases).length]')" \
  '["rerun","v1.1.0","stub-sonnet-a",[1,1],6]'
# #713: both baselines record where the plugin was loaded from. The expected
# value is computed, because this suite itself may run under Claude Code's
# temp dir.
LOC=$(node "$REPO/scripts/evals/baseline.mjs" location "$(cd "$TMPDIR" && pwd -P)")
expect_eq "both staged baselines record the plugin location (#713)" \
  "$(jf "$S/baselines/v1.1.0.json" d.plugin_location) $(jf "$S/baselines/v1.2.0.json" d.plugin_location)" "$LOC $LOC"
expect_eq "the claude-tmp warning shows only for that location" \
  "$(grep -c "under Claude Code's temp dir" <<< "$OUTPUT")" "$([ "$LOC" = claude-tmp ] && echo 1 || echo 0)"

record first
expect_eq "--record: exit 0" "$?" 0
expect_eq "--record copies both baselines and the trend line" "$(quality_state | grep -c missing)" 0
expect_eq "HEAD baseline recorded" \
  "$(jf "$B12" '[d.version, d.source, d.claude_code, d.runs, d.models.sonnet.cases["case-a"].scores]')" \
  '["1.2.0","release","2.1.284",2,[0.5,0.5]]'
expect_eq "one trend line with the verdict and gate" "$(wc -l < "$TREND" | tr -d ' ') $(tail -1 "$TREND" | node -e 'const d=JSON.parse(require("fs").readFileSync(0,"utf8")); console.log(d.version, d.verdict, d.gate, d.vs)')" \
  "1 1.2.0 regressed false v1.1.0 (re-run)"
expect_has "--record names the commit to make" "$(cat "$TMP/record-first.log")" "chore(quality): record v1.2.0 eval baseline"

echo "# stored baseline matches: reuse it, run HEAD only"
before=$(sum "$B11")
rc_run reuse --version 1.2.0 --models sonnet --runs 2
expect_eq "exit 0" "$RC" 0
expect_has "reuse decision is printed" "$OUTPUT" "baseline REUSE sonnet Claude Code 2.1.284; model stub-sonnet-a"
expect_eq "only HEAD ran" "$(grep -c '^EVAL HEAD' "$STUB_LOG") $(grep -c '^EVAL PREV' "$STUB_LOG")" "1 0"
expect_eq "no worktree was created" "$(worktrees) $(leftovers)" "1 0"
expect_eq "nothing staged for the previous tag" "$([ -e "$TMP/out-reuse/staged/baselines/v1.1.0.json" ] && echo staged || echo none)" none
record reuse
expect_eq "the stored previous baseline is byte-identical after a reuse and --record" "$(sum "$B11")" "$before"
expect_eq "re-recording the same version keeps one trend line" "$(wc -l < "$TREND" | tr -d ' ')" 1
expect_has "labelled as the stored baseline" "$OUTPUT" "v1.1.0 (stored baseline)"

echo "# --head-results: reuse an earlier HEAD run, spend nothing"
rc_run headres --version 1.2.0 --models sonnet --runs 2 --head-results "$TMP/out-reuse/head"
expect_eq "no eval ran at all" "$RC $(grep -c '^EVAL' "$STUB_LOG")" "0 0"
expect_eq "run.sh records where it loaded the plugin from (#713)" "$(node "$REPO/scripts/evals/baseline.mjs" location "$(cat "$TMP/out-reuse/head/plugin-dir")")" "$LOC"
cp -R "$TMP/out-reuse/head" "$TMP/head-ctmp" && echo /private/tmp/claude-1/x/myspec-eval-plugin.AB > "$TMP/head-ctmp/plugin-dir"
rc_run headres-ctmp --version 1.2.0 --models sonnet --runs 2 --head-results "$TMP/head-ctmp"
expect_eq "--head-results: HEAD's location comes from its results, not this shell" \
  "$RC $(jf "$TMP/out-headres-ctmp/staged/baselines/v1.2.0.json" d.plugin_location)" "0 claude-tmp"
if [ "$LOC" = other ]; then
  expect_has "and the mismatch with this shell is reported" "$OUTPUT" "HEAD's results were loaded from claude-tmp, and a re-run of v1.1.0 here loads from other (#713)"
fi
# HEAD results from a plain full run hold the capability case; the previous
# tag's re-run still leaves it out: it could not change the verdict (#927).
(cd "$REPO" && scripts/evals/run.sh --mode full --models sonnet --runs 2 --out "$TMP/plainhead" >/dev/null 2>&1)
mv "$B11" "$TMP/b11.aside"
rc_run headres-plain --version 1.2.0 --models sonnet --runs 2 --head-results "$TMP/plainhead"
mv "$TMP/b11.aside" "$B11"
expect_eq "--head-results with a capability case: the previous tag does not run it" \
  "$RC $(grep -c '^CASES PREV' "$STUB_LOG") $(grep '^CASES PREV' "$STUB_LOG" | grep -c case-oc)" "0 1 0"
rc_run allcases --version 1.2.0 --models sonnet --runs 2 --all-cases
expect_eq "--all-cases: HEAD runs the unchanged capability case too" "$RC $(grep '^CASES HEAD' "$STUB_LOG" | grep -c case-oc)" "0 1"
expect_has "the ceiling is at least 20 USD" "$OUTPUT" "ceiling \$20 per run.sh call"
mkdir -p "$TMP/aside" && cp "$B11" "$TMP/aside/"
node -e 'const fs = require("fs"); const d = JSON.parse(fs.readFileSync(process.argv[1], "utf8")); d.models.sonnet.cases["case-a"].cost_usd = 30; fs.writeFileSync(process.argv[1], JSON.stringify(d));' "$B11"
mv "$B12" "$TMP/aside/"
rc_run ceiling --version 1.2.0 --models sonnet --runs 2
expect_has "and grows with the recorded cost (#927)" "$OUTPUT" "ceiling \$46 per run.sh call"
# v1.1.0 skipped its check, so HEAD selects from v1.0.0.
cp "$REPO/quality/trend.jsonl" "$TMP/trend.keep" 2>/dev/null || : > "$TMP/trend.keep"
printf '%s\n' '{"version":"1.0.0"}' '{"version":"1.1.0","skipped":"no time"}' > "$REPO/quality/trend.jsonl"
rc_run skipped --version 1.2.0 --models sonnet --runs 2
expect_has "a previous release without its own check: select from the last measured one" "$OUTPUT" "v1.1.0 ran no check of its own; capability cases are selected by what changed since v1.0.0"
cp "$TMP/trend.keep" "$REPO/quality/trend.jsonl"
MYSPEC_EVAL_MAX_COST_USD=5 rc_run ceilingset --version 1.2.0 --models sonnet --runs 2
expect_eq "a ceiling the caller set is kept" "$(grep -c 'per run.sh call' <<< "$OUTPUT")" 0
mv "$TMP/aside"/*.json "$REPO/quality/baselines/"

echo "# a case changed since the baseline: re-run that case only"
echo "prompt b, reworded" > "$REPO/evals/case-b/prompt.md"
rc_run casechg --version 1.2.0 --models sonnet --runs 2
expect_has "reason names the case" "$OUTPUT" "RERUN-CASE case-b evals/case-b/ changed since the baseline"
expect_eq "only case-b of the previous tag re-ran" "$(prevs)" "sonnet:case-b "
expect_eq "staged previous baseline merges the rerun case into the stored ones" \
  "$(jf "$TMP/out-casechg/staged/baselines/v1.1.0.json" '[Object.keys(d.models.sonnet.cases).length, d.evals.cases["case-b"] !== undefined]')" '[6,true]'
record casechg
rc_run casechg2 --version 1.2.0 --models sonnet --runs 2
expect_eq "after recording, the changed case is reused" "$(grep -c '^EVAL PREV' "$STUB_LOG")" 0

echo "# a case new since the baseline whose fixture needs what only HEAD ships"
mkdir -p "$REPO/evals/case-g" && echo "prompt g" > "$REPO/evals/case-g/prompt.md"
STUB_SCAFFOLD_FAIL_PREV=case-g rc_run newscaffold --version 1.2.0 --models sonnet --runs 2
expect_eq "exit 0: the scaffold failure on the previous tag is not an outage" "$RC" 0
expect_has "the case is named as left out" "$OUTPUT" "case-g is new since v1.1.0 and its fixture cannot be built there; left out of the comparison"
expect_has "it is compared as only in new" "$OUTPUT" "only in new (excluded): case-g"
echo "prompt b, reworded again" > "$REPO/evals/case-b/prompt.md"
STUB_SCAFFOLD_FAIL_PREV=case-b rc_run oldscaffold --version 1.2.0 --models sonnet --runs 2
expect_eq "a case already in the baseline failing its scaffold is still exit 2" "$RC" 2
expect_has "and says why" "$OUTPUT" "v1.1.0 eval run of case-b failed"
echo "prompt b, reworded" > "$REPO/evals/case-b/prompt.md"
rm -rf "$REPO/evals/case-g"
echo "lib v2" > "$REPO/evals/_fixtures/lib.sh"
rc_run fixchg --version 1.2.0 --models sonnet --runs 2
expect_has "a _fixtures/ change compares the previous tag's fixture workspaces first" "$OUTPUT" "baseline WORKSPACES evals/_fixtures/ changed since the baseline"
expect_eq "no workspace changed: nothing of the previous tag re-ran, its worktree is gone" "$(prevs)|$(worktrees) $(leftovers)" "|1 0"
expect_has "and the stored baseline is reused" "$OUTPUT" "v1.1.0 (stored baseline)"
record fixchg

echo "# Claude Code version changed: re-run the previous tag"
STUB_CC_VERSION=2.1.290 rc_run ccminor --version 1.2.0 --models sonnet --runs 2
expect_eq "a patch release reuses the baseline by default" "$(grep -c '^EVAL PREV' "$STUB_LOG")" 0
STUB_CC_VERSION=2.2.0 rc_run ccminorbump --version 1.2.0 --models sonnet --runs 2
expect_has "a minor version change re-runs by default" "$OUTPUT" "RERUN sonnet Claude Code 2.1.284 -> 2.2.0"
STUB_CC_VERSION=2.1.290 rc_run ccpatch --version 1.2.0 --models sonnet --runs 2 --cc-match exact
expect_has "--cc-match exact re-runs on any version change" "$OUTPUT" "RERUN sonnet Claude Code 2.1.284 -> 2.1.290"
expect_eq "HEAD and the previous tag ran" "$(grep -c '^EVAL HEAD' "$STUB_LOG") $(grep -c '^EVAL PREV' "$STUB_LOG")" "1 1"
expect_eq "worktree cleaned up" "$(worktrees) $(leftovers)" "1 0"

echo "# resolved model id changed or unresolved"
rc_run twomodels --version 1.2.0 --models sonnet,haiku --runs 2
expect_eq "haiku missing from the baseline: only haiku re-runs" "$(prevs)" "haiku:- "
record twomodels
STUB_MODEL_REV_haiku=b rc_run newid --version 1.2.0 --models sonnet,haiku --runs 2
expect_has "reason names the model id change" "$OUTPUT" "RERUN haiku resolved model stub-haiku-a -> stub-haiku-b"
expect_eq "only the changed model is re-run" "$(prevs)" "haiku:- "
STUB_MODEL_REV_sonnet=b rc_run newjudge --version 1.2.0 --models sonnet,haiku --runs 2
expect_has "sonnet, also the judge, changed: haiku re-runs for the judge" "$OUTPUT" \
  "RERUN haiku judge sonnet resolved stub-sonnet-a -> stub-sonnet-b"
expect_eq "both models re-run, the judge probed once with sonnet" "$(prevs) $(grep -c '^PROBE sonnet' "$STUB_LOG")" "sonnet:- haiku:-  1"
STUB_MODEL_REV_sonnet=b rc_run judgeonly --version 1.2.0 --models haiku --runs 2
expect_eq "judge alias not among --models: probed on its own, recorded in the staged baseline" \
  "$(grep -c '^PROBE sonnet' "$STUB_LOG") $(jf "$TMP/out-judgeonly/staged/baselines/v1.2.0.json" 'd.judge_model_id')" "1 stub-sonnet-b"
expect_has "and its change re-runs haiku" "$OUTPUT" "RERUN haiku judge sonnet resolved stub-sonnet-a -> stub-sonnet-b"
STUB_PROBE_FAIL=1 rc_run noprobe --version 1.2.0 --models sonnet --runs 2
expect_has "a failed probe means rerun, with the reason" "$OUTPUT" "RERUN sonnet model id not resolved now (probe failed"
expect_has "the judge's failed probe says every model re-runs next time" "$OUTPUT" "(unresolved, and the judge: the next release re-runs every model)"
expect_eq "the staged HEAD baseline records why, never a null id" \
  "$(jf "$TMP/out-noprobe/staged/baselines/v1.2.0.json" '["model_id" in d.models.sonnet, d.models.sonnet.model_id_unresolved.startsWith("probe failed")]')" '[false,true]'
MYSPEC_EVAL_RESOLVE_MODELS=0 rc_run probeoff --version 1.2.0 --models sonnet --runs 2
expect_eq "MYSPEC_EVAL_RESOLVE_MODELS=0: no probe, and the previous tag re-runs" \
  "$(grep -c '^PROBE' "$STUB_LOG") $(grep -c '^EVAL PREV' "$STUB_LOG")" "0 1"

echo "# gate on"
record twomodels
set_config true
before=$(quality_state)
rc_run gate --version 1.2.0 --models sonnet,haiku --runs 2
expect_eq "regressed with the gate on: exit 1" "$RC" 1
expect_has "blocking message" "$OUTPUT" "REGRESSED on sonnet,haiku and the gate is on"
expect_eq "quality/ untouched on a blocked release" "$(quality_state)" "$before"

echo "# gateModels: only the listed models block"
echo 1 > "$REPO/STUB_SCORE_sonnet"
rc_run gate-nokey-haiku --version 1.2.0 --models sonnet,haiku --runs 2
expect_eq "no gateModels key, Haiku-only regression: every model gates, exit 1" \
  "$RC $(jf "$TMP/out-gate-nokey-haiku/compare.json" '[d.models.sonnet.verdict, d.models.haiku.verdict]')" '1 ["no-change","regressed"]'
expect_has "no key: blocks on haiku" "$OUTPUT" "REGRESSED on haiku and the gate is on"
set_config true '["sonnet"]'
rc_run gate-sonnet-haiku --version 1.2.0 --models sonnet,haiku --runs 2
expect_eq "gateModels [sonnet], Haiku-only regression: exit 0" "$RC" 0
expect_has "the header names the gating models" "$OUTPUT" "gate=on (sonnet)"
expect_has "the Haiku regression is a report-only warning" "$OUTPUT" "WARNING: REGRESSED on haiku; report-only (not in gateModels"
expect_has "and the release is not blocked" "$OUTPUT" "no gating model regressed; not blocking"
expect_eq "both models still ran and are staged" \
  "$(jf "$TMP/out-gate-sonnet-haiku/staged/baselines/v1.2.0.json" 'Object.keys(d.models).sort()')" '["haiku","sonnet"]'
rm "$REPO/STUB_SCORE_sonnet"
echo 1 > "$REPO/STUB_SCORE_haiku"
rc_run gate-sonnet-sonnet --version 1.2.0 --models sonnet,haiku --runs 2
expect_eq "gateModels [sonnet], Sonnet regression: exit 1" "$RC" 1
expect_has "blocks on sonnet" "$OUTPUT" "REGRESSED on sonnet and the gate is on"
rm "$REPO/STUB_SCORE_haiku"
rc_run gate-sonnet-both --version 1.2.0 --models sonnet,haiku --runs 2
expect_eq "gateModels [sonnet], both regressed: exit 1 and Haiku still warned" "$RC" 1
expect_has "Haiku warned alongside the block" "$OUTPUT" "WARNING: REGRESSED on haiku"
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
set_config false
rc_run haiku-only --version 1.2.0 --models haiku --runs 2
set_config true '["sonnet"]'
rc_run gate-notcompared --version 1.2.0 --models sonnet,haiku --runs 2 --head-results "$TMP/out-haiku-only/head"
expect_eq "gateModels [sonnet] but the results hold no sonnet: exit 2 after the comparison" \
  "$RC $(jf "$TMP/out-gate-notcompared/compare.json" 'Object.keys(d.models)')" '2 ["haiku"]'
expect_has "names the model missing from the comparison" "$OUTPUT" "gateModels lists sonnet, which the comparison (haiku) does not hold"
set_config true
rc_run gate-partial --version 1.2.0 --models sonnet,haiku --runs 2 --case 'case-[a-e]'
expect_eq "a --case run never exits 1, even regressed with the gate on" "$RC" 0
expect_has "and says so" "$OUTPUT" "REGRESSED on a partial run (--case); never a gate"
record gate-partial
expect_eq "--record refuses a partial run: exit 2" "$? $(quality_state)" "2 $before"
rc_run gate-small --version 1.2.0 --models sonnet --runs 2 --case 'case-[ab]'
expect_eq "2 paired cases: insufficient-data, exit 0" "$RC $(jf "$TMP/out-gate-small/compare.json" d.verdict)" "0 insufficient-data"
echo 1 > "$REPO/STUB_SCORE"
rc_run gate-ok --version 1.2.0 --models sonnet,haiku --runs 2
expect_eq "not regressed with the gate on: exit 0" "$RC" 0
expect_has "verdict printed" "$OUTPUT" "verdict no-change"
echo 0.5 > "$REPO/STUB_SCORE"
set_config false

echo "# failures: exit 2, worktree removed"
rm -rf "$REPO/quality/baselines" "$TREND"
STUB_FAIL_PREV=1 rc_run failprev --version 1.2.0 --models sonnet --runs 1
expect_eq "previous-tag eval failure: exit 2" "$RC" 2
expect_has "failure is named" "$OUTPUT" "v1.1.0 eval run failed"
expect_eq "worktree removed on the failure path" "$(worktrees) $(leftovers)" "1 0"
expect_eq "nothing staged or recorded" "$([ -e "$TMP/out-failprev/staged" ] && echo staged || echo none) $(quality_state)" "none missing missing missing"

STUB_FAIL_HEAD=1 rc_run failhead --version 1.2.0 --models sonnet --runs 1
expect_eq "HEAD eval failure: exit 2, previous tag never runs" "$RC $(grep -c '^EVAL PREV' "$STUB_LOG")" "2 0"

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
expect_eq "default models: sonnet only, on both sides" "$RC $(grep '^EVAL' "$STUB_LOG" | awk '{print $2 ":" $4}' | tr '\n' ' ')" "0 HEAD:sonnet PREV:sonnet "
record default
rc_run addhaiku --version 1.2.0 --models sonnet,haiku
expect_has "--models sonnet,haiku after a sonnet-only release: haiku has no stored results" "$OUTPUT" "baseline RERUN haiku baseline has no haiku results"
expect_eq "so only haiku re-runs on the previous tag, with its modelTags, and both models compare" \
  "$RC $(prevs)$(grep -c '^TAGS haiku trigger,near-miss' "$STUB_LOG") $(jf "$TMP/out-addhaiku/compare.json" 'Object.keys(d.models).sort()')" '0 haiku:- 2 ["haiku","sonnet"]'
rm -rf "$REPO/quality/baselines" "$TREND"
rc_run suite1 --version 1.2.0 --models sonnet,haiku
H="$TMP/out-suite1/staged/baselines/v1.2.0.json"
expect_eq "no --runs: no --runs flag reaches run.sh or claude" "$(grep -c -- '--runs' "$STUB_LOG")" 0
expect_eq "each case runs its own count: capability cases once, the rest 3 times" \
  "$(jf "$H" 'Object.entries(d.models.sonnet.cases).map(([c, v]) => c.slice(5) + v.scores.length).join(" ")')" "a3 b3 c1 d3 e1 f3"
expect_has "haiku gets the modelTags filter as --tag flags" "$(cat "$STUB_LOG")" "TAGS haiku trigger,near-miss"
expect_eq "sonnet runs unfiltered" "$(grep -c '^TAGS sonnet' "$STUB_LOG")" 0
expect_eq "haiku ran only the trigger and near-miss cases; the previous tag no capability case (#927)" \
  "$(jf "$H" 'Object.keys(d.models.haiku.cases).join(" ")') | $(jf "$TMP/out-suite1/staged/baselines/v1.1.0.json" 'Object.keys(d.models.haiku.cases).join(" ")')" \
  "case-a case-b case-e case-f | case-a case-b case-f"
expect_eq "the previous tag ran the same run counts per regression case" \
  "$(jf "$TMP/out-suite1/staged/baselines/v1.1.0.json" 'Object.entries(d.models.sonnet.cases).map(([c, v]) => c.slice(5) + v.scores.length).join(" ")')" "a3 b3 d3 f3"
expect_eq "baselines record tiers and every case's workspace hash" \
  "$(jf "$H" '[d.evals.tiers["case-c"], d.evals.tiers["case-d"], /^[0-9a-f]{16}$/.test(d.evals.workspaces["case-c"]), d.evals.workspaces["case-a"]]')" \
  '["capability","regression",true,"none"]'
expect_eq "capability cases stay out of the verdict, listed as only in new" \
  "$(jf "$TMP/out-suite1/compare.json" '[d.models.sonnet.n_paired, d.models.sonnet.only_new.join(" ")]')" '[4,"case-c case-e"]'

echo "# adaptiveModels: once, then twice more for a failed regression case"
SET_ADAPTIVE='["sonnet"]' SET_MODEL_TAGS='{"haiku": ["trigger", "near-miss"]}' set_config true '["sonnet"]'
rc_run adaptive --version 1.2.0 --models sonnet,haiku
HA="$TMP/out-adaptive/staged/baselines/v1.2.0.json"
expect_eq "HEAD (every run fails): regression cases end with 3 runs, capability cases with 1" \
  "$(jf "$HA" 'Object.entries(d.models.sonnet.cases).map(([c, v]) => c.slice(5) + v.scores.length).join(" ")')" "a3 b3 c1 d3 e1 f3"
expect_eq "HEAD sonnet: one first pass at --runs 1, then one --runs 2 retry per failed regression case" \
  "$(grep '^RUNS HEAD sonnet' "$STUB_LOG" | cut -d' ' -f4,5 | sort | tr '\n' ' ')" "- 1 case-a 2 case-b 2 case-d 2 case-f 2 "
expect_eq "the previous tag (every run passes) runs adaptively too, and retries nothing" \
  "$(grep '^RUNS PREV sonnet' "$STUB_LOG" | cut -d' ' -f4,5 | sort -u | tr '\n' ' ')" "- 1 "
expect_eq "haiku is not adaptive: its cases keep their own run counts" "$(grep '^RUNS HEAD haiku' "$STUB_LOG" | cut -d' ' -f5 | sort -u)" "own"
expect_has "the retries are announced" "$OUTPUT" "sonnet: retrying 4 failed regression case(s)"
rc_run adaptive-runs --version 1.2.0 --models sonnet --runs 2
expect_eq "--runs N switches adaptive runs off" "$(grep '^RUNS' "$STUB_LOG" | cut -d' ' -f5 | sort -u)" "2"
SET_MODEL_TAGS='{"haiku": ["trigger", "near-miss"]}' set_config true '["sonnet"]'
record suite1

echo "lib comment" >> evals/_fixtures/lib.sh
block "rules v2, regenerated"
git commit -qam "fixtures: comment only; regenerated project instructions"
rc_run suite2 --version 1.2.0 --models sonnet,haiku
expect_has "_fixtures/ changed: the workspaces are compared" "$OUTPUT" "baseline WORKSPACES"
expect_eq "no workspace changed and only case-e's generated block did: nothing of the previous tag re-ran" "$(prevs)" ""
expect_eq "every reused case kept its stored results" "$(jf "$TMP/out-suite2/compare.json" 'd.old.label')" "v1.1.0 (stored baseline)"
record suite2

# shellcheck disable=SC2016 # lib.sh expands it, not this script
printf 'ws() { echo base > ws.txt; echo extra > "$1.txt"; }\n' > evals/_fixtures/lib.sh
git commit -qam "fixtures: the workspaces of case-c and case-d grow a file"
rc_run suite3 --version 1.2.0 --models sonnet,haiku
expect_has "the changed workspace is named" "$OUTPUT" "RERUN-CASE case-d its fixture workspace changed since the baseline"
expect_eq "only case-d re-ran, on sonnet only (haiku's modelTags exclude it; case-c is a capability case)" "$(prevs)" "sonnet:case-d "
expect_eq "the staged previous baseline carries the new workspace hashes" \
  "$(jf "$TMP/out-suite3/staged/baselines/v1.1.0.json" 'd.evals.workspaces["case-c"] === JSON.parse(require("fs").readFileSync(process.argv[1].replace(/staged.*/, "prev-workspaces.json"), "utf8"))["case-c"]')" true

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
expect_eq "the hashes staged for the baseline leave the git setup out" \
  "$(node scripts/evals/workspaces.mjs "$REPO" --out "$TMP/ws-plain.json" && jf "$TMP/ws-plain.json" 'd["case-c"]') $(jf "$TMP/out-gitsetup-config/head-workspaces.json" 'd["case-c"]')" \
  "$(jf "$TMP/out-gitsetup-same/head-workspaces.json" 'd["case-c"] + " " + d["case-c"]')"
git rm -rq --cached evals/_fixtures && git commit -qm "no fixtures" && git tag -f v1.1.9 >/dev/null && git add evals && git commit -qm "fixtures back"
rc_run samews-none --version 1.2.0 --models sonnet
expect_has "the old fixtures cannot be read: a warning" "$OUTPUT" "warning: cannot build the workspaces of v1.1.9's fixtures"
expect_has "and every case naming the changed fixture runs" "$(grep '^CASES HEAD' "$STUB_LOG")" "case-c,case-d,case-e"
git tag -d v1.1.9 >/dev/null && git reset -q --hard "$base"

echo "# the version bump after a baseline does not make its workspaces look changed"
mkdir -p framework-files
manifest() { printf '{"frameworkVersion": "%s"}\n' "$1" > framework-files/manifest.json; }
# shellcheck disable=SC2016 # lib.sh expands it, not this script
printf 'ws() { cat "$(dirname "${BASH_SOURCE[0]}")/../../framework-files/manifest.json" > ws.txt; }\n' > evals/_fixtures/lib.sh
manifest 1.1.0
git add framework-files && git commit -qam "a workspace holds the version"
rc_run bump1 --version 1.2.0 --models sonnet
record bump1
manifest 1.2.0
git commit -qam "chore: bump to v1.2.0" && git tag v1.2.0
echo "# comment" >> evals/_fixtures/lib.sh
git commit -qam "fixtures: comment only"
rc_run bump2 --version 1.3.0 --models sonnet
expect_has "after the bump: the workspaces are compared" "$OUTPUT" "baseline WORKSPACES"
expect_eq "after the bump: no case counts as changed" "$RC $(grep -c RERUN <<< "$OUTPUT")" "0 0"
# A re-run of one changed case refreshes that baseline. Its hashes still hold
# the version from before the bump, so the next check must build with it too.
echo "x" >> evals/case-d/prompt.md
git commit -qam "case-d: changed"
rc_run bump3 --version 1.3.0 --models sonnet
expect_has "a changed case re-runs and refreshes the baseline" "$OUTPUT" "RERUN-CASE case-d"
record bump3
echo "# another comment" >> evals/_fixtures/lib.sh
git commit -qam "fixtures: another comment"
rc_run bump4 --version 1.3.0 --models sonnet
expect_has "after the refresh: the workspaces are compared" "$OUTPUT" "baseline WORKSPACES"
expect_eq "after the refresh: no case counts as changed" "$RC $(grep -c RERUN <<< "$OUTPUT")" "0 0"
git tag -d v1.2.0 >/dev/null && git reset -q --hard "$base"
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
# HEAD scores 0.5: at threshold 0.5 only the errored run could fail it.
(cd "$REPO" && MYSPEC_EVALS_STRICT=1 MYSPEC_EVAL_THRESHOLD=0.5 scripts/evals/run.sh --mode full --models sonnet --runs 2 --case case-c --out "$TMP/out-strict" > "$TMP/strict.log" 2>&1)
expect_eq "strict run.sh: an error its retry replaced is not below threshold, exit 0" "$?" 0
unset STUB_ERROR_HEAD

echo "# --case with an extglob alternation runs each matched case by name"
rc_run case-alt --version 1.2.0 --models sonnet --runs 1 --case '@(case-a|case-f)'
expect_eq "--case @(a|b): exit 0" "$RC" 0
expect_eq "each matched case ran on its own, nothing else" "$(grep '^EVAL HEAD' "$STUB_LOG" | awk '{print $5}' | sort | tr '\n' ' ')" "case-a case-f "

echo "# with/without lift (#589)"
# case-b and case-d carry the lift tag. Without the plugin case-b scores as
# well as HEAD (0.5, no lift) and case-d scores 0 (lift +0.5).
for c in b d; do printf -- '---\ntags: [quality]\n---\nprompt %s\n' "$c" > "evals/case-$c/prompt.md"; done
git commit -qam "tag two cases for the lift"
echo 0.5 > STUB_SCORE_WITHOUT_case-b
SET_LIFT='{"models": ["sonnet"], "tags": ["quality"], "runs": 2}' set_config false
L12="$TMP/out-lift1/staged/baselines/v1.2.0.json"
rc_run lift1 --version 1.2.0 --models sonnet,haiku
expect_eq "lift: exit 0" "$RC" 0
expect_has "no lift in the previous baseline: measure it" "$OUTPUT" "lift RUN sonnet the previous baseline has no sonnet lift"
expect_eq "one with/without run, sonnet only, on the tagged cases, the configured runs" "$(grep '^ABLATION' "$STUB_LOG")" "ABLATION sonnet - 2 quality"
expect_eq "per-case lift stored in the staged baseline" \
  "$(jf "$L12" '[d.lift.sonnet.model_id, d.lift.sonnet.measured_on, d.lift.sonnet.cases["case-b"].lift, d.lift.sonnet.cases["case-d"].lift, d.lift.sonnet.cases["case-d"].without]')" \
  '["stub-sonnet-a","1.2.0",0,0.5,[0,0]]'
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
expect_eq "a re-run previous baseline keeps its stored lift" "$(jf "$TMP/out-lift3/staged/baselines/v1.1.0.json" 'd.lift.sonnet.measured_on')" "1.1.0"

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

echo
echo "eval-release-check: $pass passed, $fail failed"
[ "$fail" = 0 ]
