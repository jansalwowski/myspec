#!/usr/bin/env bash
# Release eval check: run HEAD's full eval suite, compare it case by case with
# the previous release, stage the baseline and trend line. Maintainer
# tooling: not shipped. Called by the /release skill (RELEASING.md).
#
# Usage:
#   scripts/evals/release-check.sh --version X.Y.Z [--prev-tag vA.B.C]
#       [--runs N] [--models sonnet[,haiku]] [--case <glob>] [--out <dir>]
#       [--head-results <dir>] [--cc-match exact|minor] [--lift auto|always|never]
#       [--all-cases]
#   scripts/evals/release-check.sh --record <out-dir>
#   scripts/evals/release-check.sh --version X.Y.Z --skip "<reason>"
#
#   --version       the version being released (names the baseline file)
#   --prev-tag      default: the latest tag reachable from HEAD
#   --runs          default: each case's own count (`runs:` in prompt.md, else
#                   3; capability cases run once). N runs every case N times.
#   --models        default: sonnet. Add haiku (report-only) for a new Haiku
#                   model or a release that rewrites skill descriptions; the
#                   previous tag then runs it too. quality/release-check.json
#                   "modelTags" limits a model to the cases carrying one of
#                   its tags (haiku: trigger, near-miss), on both sides.
#   --case          restrict to a case glob: a partial run, never recordable,
#                   never exit 1
#   --head-results  reuse an earlier run.sh results dir for HEAD, spend nothing on it
#   --cc-match      minor (default): only a major.minor Claude Code change re-runs
#                   the previous tag; exact: any version change does
#   --lift          auto (default): measure the with/without lift (step 2b)
#                   only for a model whose resolved id differs from the one
#                   the previous baseline's lift was measured on, else carry
#                   that lift; always: measure; never: neither
#   --all-cases     run every capability case on HEAD. Default: only those whose
#                   skill, fixture workspace or own files changed since the
#                   previous tag, or that name a changed _shared file (#927).
#                   They never gate. Use it when a model changed.
#   --record       after the maintainer's go: copy what a check staged in
#                   <out-dir>/staged/ into quality/ (baselines, trend line)
#   --skip          record {"skipped": "<reason>"} in quality/trend.jsonl, run nothing
#
# Steps of a check:
#   1. hash the workspace each case's fixture builds (workspaces.mjs), then
#      run.sh --mode full on HEAD           → <out>/head/
#      After an evals/_fixtures/ change the workspaces are also built with the
#      old fixtures: a case whose workspace stayed the same is not selected.
#   2. resolve each model alias to its model id (one tiny `claude -p` call per
#      model; MYSPEC_EVAL_RESOLVE_MODELS=0 skips it, which forces step 3 to
#      re-run the previous tag next time: an unresolved id is never reused)
#   2b. with/without lift (quality/release-check.json "lift": models, case
#      tags, runs): run.sh --ablation with-without on HEAD for the cases
#      carrying one of the tags → <out>/lift/; baseline.mjs lift stores the
#      per-case lift in the baseline and lists the cases with none. Only when
#      the model changed (--lift); a failed run is a warning, never a verdict.
#   3. previous release: reuse quality/baselines/<prev-tag>.json where it still
#      holds (baseline.mjs check). Otherwise run the same evals/ against a
#      temporary git worktree of <prev-tag> with HEAD's evals/ copied in
#      (same cases, old plugin): the whole suite for models that need it,
#      single cases whose inputs changed for the rest. After an
#      evals/_fixtures/ change, the worktree's workspace hashes decide which
#      cases those are. A case new since the baseline whose fixture cannot be
#      built on the previous tag (every run a scaffold failure) is left out.
#   4. compare.mjs previous vs HEAD         → report, <out>/compare.json
#   5. stage baselines and the trend line in <out>/staged/. Nothing touches
#      quality/ until --record.
#
# Gate: quality/release-check.json "gate": false reports only; "gate": true
# makes a regressed verdict exit 1, but only when a model "gateModels" lists
# regressed (no key: every model that ran gates). Every model still runs and
# is reported; a regression on any other model is a report-only warning. A
# --case run never exits 1. With the gate on, a gateModels list must name
# only models that run: an empty list, or an entry missing from --models
# (checked before any eval) or from compare.json (checked after the
# comparison), exits 2 instead of letting the gate block on nothing.
#
# Environment: MYSPEC_EVAL_MAX_COST_USD, each run.sh call's cost ceiling;
# default 1.5 times what every case cost when it last ran, at least 20.
# MYSPEC_EVAL_CONCURRENCY, parallel runs, default 8 here (run.sh alone: 4).
#
# Exit status: 0 done (report-only, not regressed, or partial) · 1 regressed
# and the gate is on · 2 infrastructure error (bad arguments, a gateModels list
# that gates nothing, eval run failed, unreadable results, nothing staged). The
# temporary worktree is removed and the running eval killed on every exit path,
# including an interrupt.

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
QUALITY_DIR="$REPO_ROOT/quality"
CONFIG="$QUALITY_DIR/release-check.json"
CLAUDE_BIN="${MYSPEC_EVAL_CLAUDE:-claude}"

die() { echo "release-check: $*" >&2; exit 2; }
usage() { awk 'NR > 1 && !/^#/ { exit } NR > 1 { sub(/^# ?/, ""); print }' "${BASH_SOURCE[0]}"; }

VERSION="" PREV_TAG="" RUNS="" MODELS="sonnet" CASE_GLOB="" OUT="" HEAD_RESULTS="" SKIP_REASON="" SKIP=0
RECORD_FROM="" CC_MATCH="minor" LIFT="auto" ALL_CASES=""
while [ $# -gt 0 ]; do
  case "$1" in
    --version) VERSION="${2:-}"; shift 2 ;;
    --prev-tag) PREV_TAG="${2:-}"; shift 2 ;;
    --runs) RUNS="${2:-}"; shift 2 ;;
    --models) MODELS="${2:-}"; shift 2 ;;
    --case) CASE_GLOB="${2:-}"; shift 2 ;;
    --out) OUT="${2:-}"; shift 2 ;;
    --head-results) HEAD_RESULTS="${2:-}"; shift 2 ;;
    --cc-match) CC_MATCH="${2:-}"; shift 2 ;;
    --lift) LIFT="${2:-}"; shift 2 ;;
    --all-cases) ALL_CASES=1; shift ;;
    --record) RECORD_FROM="${2:-}"; shift 2 ;;
    --skip) SKIP=1; SKIP_REASON="${2:-}"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "release-check: unknown argument: $1" >&2; usage >&2; exit 2 ;;
  esac
done

command -v node >/dev/null 2>&1 || die "node is not on PATH"
cd "$REPO_ROOT" || die "cannot cd to $REPO_ROOT"

# ------------------------------------------------------------ --record
if [ -n "$RECORD_FROM" ]; then
  S="$RECORD_FROM/staged"
  [ -f "$S/trend.jsonl" ] || die "nothing staged in $RECORD_FROM (not a release-check output dir?)"
  [ -f "$S/partial" ] && die "$RECORD_FROM is a partial run ($(cat "$S/partial")); it cannot be recorded"
  mkdir -p "$QUALITY_DIR/baselines" || die "cannot create $QUALITY_DIR/baselines"
  for f in "$S"/baselines/*.json; do
    [ -f "$f" ] || continue
    cp "$f" "$QUALITY_DIR/baselines/" || die "cannot copy $f"
    echo "release-check: recorded quality/baselines/$(basename "$f")"
  done
  node "$SCRIPT_DIR/baseline.mjs" append --from "$S/trend.jsonl" --out "$QUALITY_DIR/trend.jsonl" || exit 2
  v=$(node -e 'console.log(JSON.parse(require("fs").readFileSync(process.argv[1], "utf8").trim().split("\n").pop()).version)' "$S/trend.jsonl")
  echo "release-check: recorded a quality/trend.jsonl line"
  echo "release-check: commit it before the bump: chore(quality): record v$v eval baseline"
  exit 0
fi

[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "--version X.Y.Z is required"
case "$RUNS" in *[!0-9]*|0|0*) die "--runs must be a positive integer" ;; esac
case "$CC_MATCH" in exact|minor) ;; *) die "--cc-match exact|minor" ;; esac
case "$LIFT" in auto|always|never) ;; *) die "--lift auto|always|never" ;; esac

if [ "$SKIP" = 1 ]; then
  [ -n "$SKIP_REASON" ] || die "--skip needs a reason"
  node "$SCRIPT_DIR/baseline.mjs" skip --version "$VERSION" --reason "$SKIP_REASON" --out "$QUALITY_DIR/trend.jsonl" || exit 2
  echo "release-check: skipped v$VERSION ($SKIP_REASON); recorded in quality/trend.jsonl"
  exit 0
fi

# gate seed resamples gate-models model-tags: gate-models is "*" when
# gateModels is absent (every model gates), "-" for an empty list (none does);
# model-tags is "<model>=<tag>,<tag>;<model>=..." from modelTags, "-" for none;
# adaptive is adaptiveModels comma-separated, "-" for none.
read -r GATE SEED RESAMPLES GATE_MODELS MODEL_TAGS ADAPTIVE_MODELS LIFT_MODELS LIFT_TAGS LIFT_RUNS < <(node -e '
  const fs = require("fs");
  const c = fs.existsSync(process.argv[1]) ? JSON.parse(fs.readFileSync(process.argv[1], "utf8")) : {};
  const g = c.gateModels;
  if (g !== undefined && !(Array.isArray(g) && g.every((m) => typeof m === "string" && /^[\w.-]+$/.test(m)))) {
    throw new Error("gateModels must be an array of model aliases");
  }
  const t = c.modelTags ?? {};
  const okTags = (v) => Array.isArray(v) && v.length > 0 && v.every((x) => typeof x === "string" && /^[\w:.-]+$/.test(x));
  if (typeof t !== "object" || Array.isArray(t) || !Object.entries(t).every(([m, v]) => /^[\w.-]+$/.test(m) && okTags(v))) {
    throw new Error("modelTags must map model aliases to non-empty arrays of tags");
  }
  const mt = Object.entries(t).map(([m, v]) => `${m}=${v.join(",")}`).join(";") || "-";
  const a = c.adaptiveModels ?? [];
  if (!(Array.isArray(a) && a.every((m) => typeof m === "string" && /^[\w.-]+$/.test(m)))) {
    throw new Error("adaptiveModels must be an array of model aliases");
  }
  const l = c.lift ?? { models: [] };
  // The same characters run.sh --model-tags accepts: aliases without ":", tags with it.
  const names = (v, re) => Array.isArray(v) && v.every((m) => typeof m === "string" && re.test(m));
  if (!(names(l.models, /^[\w.-]+$/) && (l.models.length === 0 || (names(l.tags, /^[\w:.-]+$/) && l.tags.length > 0)) && (l.runs === undefined || (Number.isInteger(l.runs) && l.runs > 0)))) {
    throw new Error("lift must be {models: [aliases], tags: [non-empty], runs?: positive integer}");
  }
  console.log([c.gate === true, c.seed ?? 42, c.resamples ?? 10000, g === undefined ? "*" : g.join(",") || "-", mt, a.join(",") || "-",
    l.models.join(",") || "-", (l.tags ?? []).join(",") || "-", l.runs ?? "-"].join(" "));
' "$CONFIG") || die "unreadable $CONFIG"
[ -n "${LIFT_RUNS:-}" ] || die "unreadable $CONFIG"
TAG_ARGS=()
if [ "$MODEL_TAGS" != - ]; then
  IFS=';' read -r -a _mt <<< "$MODEL_TAGS"
  for e in "${_mt[@]}"; do TAG_ARGS+=(--model-tags "$e"); done
fi

# gate_models_check <models csv> <where they come from> <verb>: the one rule
# that keeps the gate from switching off silently. With the gate on and a gateModels
# list, the list must be non-empty and every entry must be one of <models>
# (exact match: "Sonnet" is not "sonnet"). A partial (--case) run never gates.
gate_models_check() {
  [ "$GATE" = true ] && [ "$GATE_MODELS" != '*' ] && [ -z "$CASE_GLOB" ] || return 0
  [ "$GATE_MODELS" != - ] || die "gateModels is empty in quality/release-check.json: the gate would block on nothing; list a model, drop the key (every model gates), or set \"gate\": false"
  local m missing=()
  for m in ${GATE_MODELS//,/ }; do
    case ",$1," in *",$m,"*) ;; *) missing+=("$m") ;; esac
  done
  [ "${#missing[@]}" = 0 ] || die "gateModels lists ${missing[*]}, which $2 ($1) does not $3; the gate would not block on it (quality/release-check.json)"
}

if [ -z "$PREV_TAG" ]; then
  PREV_TAG=$(git describe --tags --abbrev=0 --exclude '*-*' HEAD 2>/dev/null) || PREV_TAG=""
  if [ "$PREV_TAG" = "v$VERSION" ]; then PREV_TAG=$(git describe --tags --abbrev=0 --exclude '*-*' HEAD^ 2>/dev/null) || PREV_TAG=""; fi
elif ! git rev-parse --verify --quiet "$PREV_TAG^{commit}" >/dev/null; then
  die "tag not found: $PREV_TAG"
fi

[ -n "$OUT" ] || OUT="$REPO_ROOT/.eval-results/$(date -u +%Y%m%dT%H%M%SZ)-release-check-$$"
mkdir -p "$OUT" || die "cannot create $OUT"
OUT="$(cd "$OUT" && pwd)"
STAGE="$OUT/staged"
rm -rf "$STAGE"

WT="" WT_PARENT="" CHILD="" OLD_FX=""
cleanup() {
  if [ -n "$CHILD" ]; then
    kill -TERM -- "-$CHILD" 2>/dev/null || kill -TERM "$CHILD" 2>/dev/null
    wait "$CHILD" 2>/dev/null
    CHILD=""
  fi
  if [ -n "$WT" ]; then
    git -C "$REPO_ROOT" worktree remove --force "$WT" >/dev/null 2>&1
    git -C "$REPO_ROOT" worktree prune >/dev/null 2>&1
    WT=""
  fi
  if [ -n "$WT_PARENT" ]; then rm -rf "$WT_PARENT"; WT_PARENT=""; fi
  if [ -n "$OLD_FX" ]; then rm -rf "$OLD_FX"; OLD_FX=""; fi
}
trap cleanup EXIT
trap 'echo "release-check: interrupted" >&2; exit 2' INT TERM HUP

# run_suite <out> <models> [plugin-dir] [case glob]: the full suite, report-only,
# 0 or 2. run.sh runs in its own process group, in the background, so an
# interrupt kills it and every eval under it at once instead of waiting.
run_suite() {
  local args=(--mode full --models "$2" --out "$1") glob="${4:-$CASE_GLOB}" rc
  [ -n "$RUNS" ] && args+=(--runs "$RUNS")
  # Both sides run adaptively, so the previous tag's re-run pairs with HEAD.
  [ -z "$RUNS" ] && [ "$ADAPTIVE_MODELS" != - ] && args+=(--adaptive-models "$ADAPTIVE_MODELS")
  args+=(${TAG_ARGS[@]+"${TAG_ARGS[@]}"})
  # Both sides skip the capability and on-change cases whose inputs did not
  # change since the last measured release; results from --head-results may come
  # from a run that kept them. The previous tag skips every capability case:
  # they are report-only, and compare with their last recorded score (#927).
  [ -n "$SINCE" ] && [ -z "$ALL_CASES" ] && [ -z "$HEAD_RESULTS" ] && args+=(--changed-since "$SINCE" ${SAME_WS_ARGS[@]+"${SAME_WS_ARGS[@]}"})
  [ -n "${3:-}" ] && args+=(--skip-tag capability)
  [ -n "$glob" ] && args+=(--case "$glob")
  [ -n "${3:-}" ] && args+=(--plugin-dir "$3")
  set -m
  MYSPEC_EVALS_STRICT=0 "$SCRIPT_DIR/run.sh" "${args[@]}" &
  CHILD=$!
  set +m
  wait "$CHILD"
  rc=$?
  CHILD=""
  return "$rc"
}

# resolve_model_id <alias>: prints "<id>", or "!<why it could not be resolved>".
resolve_model_id() {
  if [ "${MYSPEC_EVAL_RESOLVE_MODELS:-1}" != 1 ]; then echo "!probe disabled (MYSPEC_EVAL_RESOLVE_MODELS=0)"; return 0; fi
  local d
  d=$(mktemp -d) || { echo "!mktemp failed"; return 0; }
  printf 'Reply with the single word OK.\n' > "$d/prompt"
  (cd "$d" && perl -e 'alarm shift; exec @ARGV' 90 "$CLAUDE_BIN" -p --model "$1" --output-format json \
    --max-turns 1 --strict-mcp-config --setting-sources "" --tools "" < prompt > out.json 2>err.txt)
  echo "exit $?" >> "$d/err.txt"
  node -e '
    const fs = require("fs");
    try {
      const s = fs.readFileSync(process.argv[1], "utf8");
      const u = JSON.parse(s.slice(s.indexOf("{"))).modelUsage ?? {};
      const best = Object.entries(u).sort((a, b) => (b[1].costUSD ?? 0) - (a[1].costUSD ?? 0))[0];
      console.log(best ? best[0] : "!probe reply had no modelUsage");
    } catch {
      const e = fs.readFileSync(process.argv[2], "utf8").trim().split("\n").slice(-2).join(" / ");
      console.log("!probe failed: " + e.slice(0, 120));
    }
  ' "$d/out.json" "$d/err.txt"
  rm -rf "$d"
}

json_field() { node -e 'try { console.log(JSON.parse(require("fs").readFileSync(process.argv[1], "utf8"))[process.argv[2]] ?? "") } catch { console.log("") }' "$1" "$2"; }

gate_models_check "$MODELS" "--models" run
echo "release-check: v$VERSION vs ${PREV_TAG:-<no previous tag>} · runs=${RUNS:-per-case} models=$MODELS${TAG_ARGS[*]:+ (${MODEL_TAGS//;/, })}${CASE_GLOB:+ case=$CASE_GLOB} · gate=$([ "$GATE" = true ] && echo "on ($([ "$GATE_MODELS" = '*' ] && echo "every model: $MODELS" || echo "$GATE_MODELS"))" || echo 'off (report-only)')"
echo "release-check: output in $OUT"

# Both sides load the plugin from under $TMPDIR (run.sh's snapshot, the previous
# tag's worktree). From Claude Code's temp dir one case passed 7 of 20 runs
# against 10 of 10 elsewhere (#713), so the baseline records the kind of place
# and the next check re-runs the previous tag when it differs.
tmp_real=$(cd "${TMPDIR:-/tmp}" 2>/dev/null && pwd -P) || die "\$TMPDIR not found: ${TMPDIR:-/tmp}"
PLUGIN_LOCATION=$(node "$SCRIPT_DIR/baseline.mjs" location "$tmp_real") || die "cannot classify \$TMPDIR"

# A release whose check was skipped measured nothing, so its changes still count
# as unmeasured: select from the last release that ran its own check.
SINCE="$PREV_TAG"
if [ -n "$PREV_TAG" ]; then
  m=$(node "$SCRIPT_DIR/baseline.mjs" measured --trend "$QUALITY_DIR/trend.jsonl" --version "${PREV_TAG#v}") || die "cannot read quality/trend.jsonl"
  if [ -n "$m" ] && [ "$m" != "$PREV_TAG" ] && git rev-parse --verify --quiet "$m^{commit}" >/dev/null; then
    SINCE="$m"
    echo "release-check: $PREV_TAG ran no check of its own; capability cases are selected by what changed since $m"
  fi
fi

# A fixed ceiling stopped a finished-but-for-27-cases check (#927): derive it
# from what the cases cost when they last ran, so it grows with the suite.
if [ -z "${MYSPEC_EVAL_MAX_COST_USD:-}" ]; then
  est=$(node "$SCRIPT_DIR/baseline.mjs" estimate --dir "$QUALITY_DIR/baselines" --evals-dir "$REPO_ROOT/evals" --models "$MODELS" ${RUNS:+--runs "$RUNS"}) || die "cannot estimate the cost"
  MYSPEC_EVAL_MAX_COST_USD=$(LC_ALL=C awk -v e="$est" 'BEGIN { c = e * 1.5; printf "%.0f", (c > 20 ? c : 20) }')
  echo "release-check: every case together costs about \$$est (last recorded costs); ceiling \$$MYSPEC_EVAL_MAX_COST_USD per run.sh call"
fi
export MYSPEC_EVAL_MAX_COST_USD
# 8 is claude plugin eval's maximum. The same 21 cases took 92 s at 8 against
# 121 s at 4, with no errored run (2026-12-28).
export MYSPEC_EVAL_CONCURRENCY="${MYSPEC_EVAL_CONCURRENCY:-8}"

# ------------------------------------------------------------------ 1. HEAD
# The workspace each case's fixture builds from this plugin: the next release
# compares them with its own after an evals/_fixtures/ change.
node "$SCRIPT_DIR/workspaces.mjs" "$REPO_ROOT" --out "$OUT/head-workspaces.json" || die "cannot hash HEAD's fixture workspaces"

# After an evals/_fixtures/ change, list the cases whose workspace it left as it
# was: this plugin with $SINCE's fixtures builds the same one. The hashes stored
# in $SINCE's baseline cannot tell: each workspace copies the plugin's version
# and framework files, so every release changes them. Without the old
# workspaces, run.sh selects every case that names the changed fixture.
# --git-setup: a changed git config, hook or exclude file counts as a change too.
SAME_WS_ARGS=()
if [ -n "$SINCE" ] && [ -z "$ALL_CASES$HEAD_RESULTS$CASE_GLOB" ] && ! git diff --quiet "$SINCE" HEAD -- evals/_fixtures; then
  OLD_FX=$(mktemp -d "${TMPDIR:-/tmp}/myspec-release-check.XXXXXX") || die "mktemp failed"
  if git archive HEAD | tar -xf - -C "$OLD_FX" && rm -rf "$OLD_FX/evals/_fixtures" \
      && git archive "$SINCE" evals/_fixtures 2>/dev/null | tar -xf - -C "$OLD_FX" \
      && node "$SCRIPT_DIR/workspaces.mjs" "$OLD_FX" --git-setup --out "$OUT/old-fixture-workspaces.json" \
      && node "$SCRIPT_DIR/workspaces.mjs" "$REPO_ROOT" --git-setup --out "$OUT/new-fixture-workspaces.json" \
      && node -e '
        const [a, b] = process.argv.slice(1).map((f) => JSON.parse(require("fs").readFileSync(f, "utf8")));
        for (const c of Object.keys(b)) if (a[c] === b[c] && !b[c].startsWith("!")) console.log(c);
      ' "$OUT/old-fixture-workspaces.json" "$OUT/new-fixture-workspaces.json" > "$OUT/same-workspace.txt"; then
    SAME_WS_ARGS=(--same-workspace "$OUT/same-workspace.txt")
    echo "release-check: evals/_fixtures/ changed since $SINCE; $(grep -c . "$OUT/same-workspace.txt") case(s) keep the same workspace and are not selected by it"
  else
    echo "release-check: warning: cannot build the workspaces of $SINCE's fixtures; the evals/_fixtures/ change selects every case that names it" >&2
  fi
  rm -rf "$OLD_FX"; OLD_FX=""
fi

if [ -n "$HEAD_RESULTS" ]; then
  [ -d "$HEAD_RESULTS" ] || die "--head-results not found: $HEAD_RESULTS"
  HEAD_DIR="$HEAD_RESULTS"
  echo "release-check: reusing HEAD results from $HEAD_DIR"
else
  HEAD_DIR="$OUT/head"
  echo "release-check: running HEAD's suite"
  run_suite "$HEAD_DIR" "$MODELS" || die "HEAD eval run failed (run.sh exit $?); no verdict"
fi
# run.sh writes where it loaded the plugin from; --head-results may come from
# another shell.
HEAD_LOCATION="$PLUGIN_LOCATION"
if [ -f "$HEAD_DIR/plugin-dir" ]; then
  HEAD_LOCATION=$(node "$SCRIPT_DIR/baseline.mjs" location "$(cat "$HEAD_DIR/plugin-dir")") || die "cannot classify $HEAD_DIR/plugin-dir"
elif [ -n "$HEAD_RESULTS" ]; then
  echo "release-check: warning: $HEAD_DIR does not say where its plugin was loaded from; recording this shell's ($PLUGIN_LOCATION)"
fi
if [ "$PLUGIN_LOCATION" = claude-tmp ] || [ "$HEAD_LOCATION" = claude-tmp ]; then
  echo "release-check: warning: a plugin was loaded from Claude Code's temp dir; some cases pass less often there (#713). Run from a shell with the system \$TMPDIR."
fi
if [ "$HEAD_LOCATION" != "$PLUGIN_LOCATION" ]; then
  echo "release-check: warning: HEAD's results were loaded from $HEAD_LOCATION, and a re-run of $PREV_TAG here loads from $PLUGIN_LOCATION (#713)"
fi

# ---------------------------------------------------------- 2. model ids
# The judge scores every model, so its alias is resolved too (baseline.mjs
# stores it as judge_model_id); one more probe only when it is not a model.
JUDGE=$(node --input-type=module -e '
  const { pathToFileURL } = await import("node:url");
  const { loadResultsDir } = await import(pathToFileURL(process.argv[1]));
  console.log(loadResultsDir(process.argv[2]).judge_model ?? "");' \
  "$SCRIPT_DIR/results.mjs" "$HEAD_DIR") || die "cannot read the judge model from $HEAD_DIR"
MID_ARGS=()
IFS=',' read -r -a model_list <<< "$MODELS"
for m in "${model_list[@]}"; do
  [ -n "$m" ] || continue
  id=$(resolve_model_id "$m")
  MID_ARGS+=(--model-id "$m=$id")
  echo "release-check: model $m -> ${id#!}$([ "${id:0:1}" = '!' ] && { [ "$m" = "$JUDGE" ] && echo ' (unresolved, and the judge: the next release re-runs every model)' || echo ' (unresolved: the next release re-runs this one)'; })"
done
if [ -n "$JUDGE" ] && [[ ",$MODELS," != *",$JUDGE,"* ]]; then
  id=$(resolve_model_id "$JUDGE")
  MID_ARGS+=(--model-id "$JUDGE=$id")
  echo "release-check: judge $JUDGE -> ${id#!}$([ "${id:0:1}" = '!' ] && echo ' (unresolved: the next release re-runs every model)')"
fi

node "$SCRIPT_DIR/baseline.mjs" write "$HEAD_DIR" --out "$OUT/head-baseline.json" --version "$VERSION" \
  --commit "$(git rev-parse HEAD)" --source release --evals-dir "$REPO_ROOT/evals" "${MID_ARGS[@]}" \
  --workspaces "$OUT/head-workspaces.json" --plugin-location "$HEAD_LOCATION" || die "cannot read HEAD results"

# ------------------------------------------------- 2b. with/without lift
# How much each quality case still gains from the plugin: the same cases run
# with --ablation with-without, which adds a no-plugin arm. The lift changes
# when the model does, so by default it is measured only then and otherwise
# carried from the previous baseline. A failed run is reported and the
# baseline records no lift, so the next release measures it.
if [ "$LIFT" != never ] && [ "$LIFT_MODELS" != - ]; then
  lift_prev=""
  [ -n "$PREV_TAG" ] && lift_prev="$QUALITY_DIR/baselines/$PREV_TAG.json"
  lift_runs="${RUNS:-$LIFT_RUNS}"
  sel_args=(--evals-dir "$REPO_ROOT/evals" --tags "$LIFT_TAGS" --runs "$lift_runs")
  # A lift model this check does not run (--models) is carried, never measured.
  lift_here="" lift_away=""
  for m in ${LIFT_MODELS//,/ }; do
    case ",$MODELS," in *",$m,"*) lift_here="$lift_here${lift_here:+,}$m" ;; *) lift_away="$lift_away${lift_away:+,}$m" ;; esac
  done
  lift_decisions=""
  for m in ${lift_away//,/ }; do lift_decisions="${lift_decisions}CARRY $m not in --models"$'\n'; done
  if [ -z "$lift_here" ]; then :
  elif [ "$LIFT" = always ]; then
    lift_decisions="$lift_decisions$(printf 'RUN %s --lift always\n' ${lift_here//,/ })"
  elif d=$(node "$SCRIPT_DIR/baseline.mjs" lift-check "$lift_prev" "$OUT/head-baseline.json" --models "$lift_here" "${sel_args[@]}"); then
    lift_decisions="$lift_decisions$d"
  else
    echo "release-check: WARNING: cannot check the lift in ${lift_prev:-the previous baseline}; measuring it" >&2
    lift_decisions="$lift_decisions$(printf 'RUN %s lift-check failed\n' ${lift_here//,/ })"
  fi
  printf '%s\n' "$lift_decisions" | grep . | sed 's/^/release-check: lift /'
  lift_run=$(printf '%s\n' "$lift_decisions" | awk '$1 == "RUN" { printf "%s%s", sep, $2; sep = "," }')
  lift_carry=$(printf '%s\n' "$lift_decisions" | awk '$1 == "CARRY" { printf "%s%s", sep, $2; sep = "," }')
  lift_args=()
  if [ -n "$lift_run" ]; then
    # A results dir left by an earlier check with the same --out would mix in.
    rm -rf "$OUT/lift"
    run_args=(--mode full --models "$lift_run" --out "$OUT/lift")
    for m in ${lift_run//,/ }; do run_args+=(--model-tags "$m=$LIFT_TAGS"); done
    [ "$lift_runs" != - ] && run_args+=(--runs "$lift_runs")
    [ -n "$CASE_GLOB" ] && run_args+=(--case "$CASE_GLOB")
    echo "release-check: measuring the lift on $lift_run (cases tagged ${LIFT_TAGS//,/ or })"
    set -m
    MYSPEC_EVALS_STRICT=0 MYSPEC_EVAL_ABLATION=with-without "$SCRIPT_DIR/run.sh" "${run_args[@]}" &
    CHILD=$!
    set +m
    wait "$CHILD"
    rc=$?
    CHILD=""
    if find "$OUT/lift" -name aggregate-result.json 2>/dev/null | grep -q . && [ "$rc" = 0 ]; then
      lift_args+=(--results "$OUT/lift" "${sel_args[@]}")
    elif [ "$rc" = 0 ]; then
      echo "release-check: no selected case is tagged ${LIFT_TAGS//,/ or }; no lift measured"
    else
      echo "release-check: WARNING: the with/without run failed (run.sh exit $rc); no lift recorded for $lift_run, the next release measures it" >&2
    fi
  fi
  [ -n "$lift_carry" ] && [ -f "$lift_prev" ] && lift_args+=(--carry-from "$lift_prev" --carry-models "$lift_carry")
  if [ "${#lift_args[@]}" -gt 0 ]; then
    echo
    # The lift never blocks a release: a failure here leaves the baseline
    # without one (baseline.mjs writes it only on success).
    node "$SCRIPT_DIR/baseline.mjs" lift "$OUT/head-baseline.json" "${lift_args[@]}" 2>&1 | tee "$OUT/lift.txt"
    [ "${PIPESTATUS[0]}" = 0 ] || echo "release-check: WARNING: cannot record the lift; the baseline has none, the next release measures it" >&2
    echo
  fi
fi

# stage <compare.json or empty>: baselines and trend line into $STAGE.
stage() {
  local cmp_args=()
  [ -n "${1:-}" ] && cmp_args=(--compare "$1")
  mkdir -p "$STAGE/baselines" || die "cannot create $STAGE"
  cp "$OUT/head-baseline.json" "$STAGE/baselines/v$VERSION.json" || die "cannot stage the baseline"
  if [ -n "${PREV_REFRESHED:-}" ]; then cp "$OUT/prev-baseline.json" "$STAGE/baselines/$PREV_TAG.json" || die "cannot stage $PREV_TAG"; fi
  node "$SCRIPT_DIR/baseline.mjs" trend --head "$OUT/head-baseline.json" --gate "$GATE" --out "$STAGE/trend.jsonl" \
    ${cmp_args[@]+"${cmp_args[@]}"} || die "cannot stage the trend line"
  if [ -n "$CASE_GLOB" ]; then
    echo "--case $CASE_GLOB" > "$STAGE/partial"
    echo "release-check: partial run (--case): nothing to record; staged files are in $STAGE for reading only"
  else
    echo "release-check: staged in $STAGE; quality/ is untouched until: $0 --record $OUT"
  fi
}

if [ -z "$PREV_TAG" ]; then
  echo "release-check: no previous tag; nothing to compare against"
  stage ""
  exit 0
fi

# --------------------------------------------------- 3. previous release
PREV_FILE="$QUALITY_DIR/baselines/$PREV_TAG.json"
PREV_WS="$OUT/prev-workspaces.json"

# make_prev_worktree: the previous tag in a temporary worktree with HEAD's
# evals/ copied in (same cases, old plugin), once.
make_prev_worktree() {
  [ -z "$WT" ] || return 0
  git rev-parse --verify --quiet "$PREV_TAG^{commit}" >/dev/null || die "tag not found: $PREV_TAG"
  local tmp_root="${TMPDIR:-/tmp}"
  WT_PARENT=$(mktemp -d "${tmp_root%/}/myspec-release-check.XXXXXX") || die "mktemp failed"
  WT="$WT_PARENT/${PREV_TAG//\//-}"
  echo "release-check: checking out $PREV_TAG in a temporary worktree $WT"
  git -C "$REPO_ROOT" worktree add --detach --quiet "$WT" "$PREV_TAG" >/dev/null 2>&1 \
    || { WT=""; die "git worktree add $PREV_TAG failed"; }
  rm -rf "$WT/evals" && cp -R "$REPO_ROOT/evals" "$WT/evals" && rm -rf "$WT/evals/results" \
    || die "cannot copy evals/ into the $PREV_TAG worktree"
}

# hash_prev_workspaces: the workspaces the previous tag's plugin builds from
# HEAD's fixtures, into $PREV_WS. A workspace holds the plugin version, and the
# baseline's hashes were made before the version bump, so the manifest of the
# commit they were made at ($PREV_WS_COMMIT) stands in while they build.
PREV_WS_COMMIT=""
hash_prev_workspaces() {
  local manifest=framework-files/manifest.json
  PREV_WS_COMMIT=$(node -e 'try { const d = JSON.parse(require("fs").readFileSync(process.argv[1], "utf8")); console.log(d.evals?.workspaces_commit ?? d.commit ?? ""); } catch { console.log(""); }' "$PREV_FILE")
  if [ -n "$PREV_WS_COMMIT" ] && git -C "$REPO_ROOT" cat-file -e "$PREV_WS_COMMIT:$manifest" 2>/dev/null; then
    git -C "$REPO_ROOT" show "$PREV_WS_COMMIT:$manifest" > "$WT/$manifest" || die "cannot read $manifest at $PREV_WS_COMMIT"
  else
    PREV_WS_COMMIT=""
  fi
  node "$SCRIPT_DIR/workspaces.mjs" "$WT" --out "$PREV_WS" || die "cannot hash $PREV_TAG's fixture workspaces"
  [ -z "$PREV_WS_COMMIT" ] || git -C "$WT" checkout -q -- "$manifest" || die "cannot restore $manifest in $WT"
}

# only_scaffold_failed <results-dir>: every run of every result under it ended
# in a fixture scaffold failure (none scored, none failed for another reason).
only_scaffold_failed() {
  node -e '
    const fs = require("fs"), path = require("path");
    const walk = (d) => fs.readdirSync(d, { withFileTypes: true }).flatMap((e) =>
      e.isDirectory() ? walk(path.join(d, e.name)) : e.name === "aggregate-result.json" ? [path.join(d, e.name)] : []);
    const runs = walk(process.argv[1]).flatMap((f) =>
      JSON.parse(fs.readFileSync(f, "utf8")).cases.flatMap((c) => Object.values(c.arms ?? {}).flat()));
    process.exit(runs.length && runs.every((r) => /^scaffold failed/.test(String(r.error ?? ""))) ? 0 : 1);
  ' "$1" 2>/dev/null
}

check_baseline() {
  node "$SCRIPT_DIR/baseline.mjs" check "$PREV_FILE" "$OUT/head-baseline.json" --models "$MODELS" \
    --evals-dir "$REPO_ROOT/evals" --cc-match "$CC_MATCH" ${CASE_GLOB:+--case "$CASE_GLOB"} "$@"
}
decisions=$(check_baseline) || die "cannot check $PREV_FILE"
if printf '%s\n' "$decisions" | grep -q '^WORKSPACES '; then
  # evals/_fixtures/ changed: hash the workspaces the previous tag's plugin
  # builds from HEAD's fixtures, and re-run only the cases whose changed.
  printf '%s\n' "$decisions" | sed 's/^/release-check: baseline /'
  make_prev_worktree
  hash_prev_workspaces
  decisions=$(check_baseline --workspaces "$PREV_WS") || die "cannot check $PREV_FILE"
fi
printf '%s\n' "$decisions" | sed 's/^/release-check: baseline /'
rerun_models=$(printf '%s\n' "$decisions" | awk '$1 == "RERUN" { printf "%s%s", sep, $2; sep = "," }')
reuse_models=$(printf '%s\n' "$decisions" | awk '$1 == "REUSE" { printf "%s%s", sep, $2; sep = "," }')
rerun_cases=$(printf '%s\n' "$decisions" | awk '$1 == "RERUN-CASE" { print $2 }')

PREV_SET="$PREV_FILE" PREV_SOURCE="stored baseline" PREV_REFRESHED=""
if [ -n "$rerun_models" ] || { [ -n "$rerun_cases" ] && [ -n "$reuse_models" ]; }; then
  make_prev_worktree
  echo "release-check: re-running $PREV_TAG in $WT"
  [ -f "$PREV_WS" ] || hash_prev_workspaces
  if [ -n "$rerun_models" ]; then
    echo "release-check: $PREV_TAG, whole suite: $rerun_models"
    run_suite "$OUT/prev/suite" "$rerun_models" "$WT" || die "$PREV_TAG eval run failed (run.sh exit $?); no verdict"
  fi
  if [ -n "$reuse_models" ]; then
    while IFS= read -r c; do
      [ -n "$c" ] || continue
      echo "release-check: $PREV_TAG, changed case $c: $reuse_models"
      run_suite "$OUT/prev/case-$c" "$reuse_models" "$WT" "$c" && continue
      rc=$?
      # A case added since the previous tag can need what only HEAD ships (a
      # framework file its fixture copies). Every run failing in its scaffold
      # is that, not an outage: leave the case out ("only in new").
      if printf '%s\n' "$decisions" | grep -qxF "RERUN-CASE $c not in the baseline" \
          && only_scaffold_failed "$OUT/prev/case-$c"; then
        echo "release-check: $c is new since $PREV_TAG and its fixture cannot be built there; left out of the comparison"
        rm -rf "$OUT/prev/case-$c"
        continue
      fi
      die "$PREV_TAG eval run of $c failed (run.sh exit $rc); no verdict"
    done <<< "$rerun_cases"
  fi
  cleanup
  if [ -z "$rerun_models" ] && ! find "$OUT/prev" -name aggregate-result.json 2>/dev/null | grep -q .; then
    # Every changed case was outside the reused models' modelTags.
    echo "release-check: no changed case runs on $reuse_models; the stored baseline stands"
  else
    merge_args=()
    [ -f "$PREV_FILE" ] && merge_args=(--merge-into "$PREV_FILE" --replace-models "$rerun_models")
    node "$SCRIPT_DIR/baseline.mjs" write "$OUT/prev" --out "$OUT/prev-baseline.json" --version "${PREV_TAG#v}" \
      --tag "$PREV_TAG" --commit "$(git rev-parse "$PREV_TAG^{commit}")" --source rerun --evals-dir "$REPO_ROOT/evals" \
      "${MID_ARGS[@]}" --workspaces "$PREV_WS" ${PREV_WS_COMMIT:+--workspaces-commit "$PREV_WS_COMMIT"} --plugin-location "$PLUGIN_LOCATION" ${merge_args[@]+"${merge_args[@]}"} || die "cannot read $PREV_TAG results"
    PREV_SET="$OUT/prev-baseline.json" PREV_SOURCE="re-run" PREV_REFRESHED=1
    [ -z "$rerun_models" ] && PREV_SOURCE="stored baseline, changed cases re-run"
  fi
fi

# ------------------------------------------------------------ 4. compare
old_scores=$(node "$SCRIPT_DIR/baseline.mjs" backfill "$PREV_SET" "$OUT/head-baseline.json" --dir "$QUALITY_DIR/baselines" --evals-dir "$REPO_ROOT/evals" --out "$OUT/compare-old.json") \
  || die "cannot read the older baselines"
[ -z "$old_scores" ] || printf '%s\n' "$old_scores" | sed 's/^/release-check: /'
case "$old_scores" in *"MODEL "*)
  [ -n "$ALL_CASES" ] || echo "release-check: a model changed since the last check; unchanged capability cases did not run on it (--all-cases runs them)" ;;
esac
cmp_args=(--seed "$SEED" --resamples "$RESAMPLES" --old-label "$PREV_TAG ($PREV_SOURCE)" --new-label "v$VERSION (HEAD)")
[ -n "$CASE_GLOB" ] && cmp_args+=(--case "$CASE_GLOB")
node "$SCRIPT_DIR/compare.mjs" "$OUT/compare-old.json" "$OUT/head-baseline.json" --json "${cmp_args[@]}" > "$OUT/compare.json"
rc=$?
[ "$rc" = 0 ] || [ "$rc" = 1 ] || die "comparison failed (compare.mjs exit $rc)"
echo
node "$SCRIPT_DIR/compare.mjs" "$OUT/compare-old.json" "$OUT/head-baseline.json" "${cmp_args[@]}" | tee "$OUT/compare.txt"
echo
gate_models_check "$(node -e 'console.log(Object.keys(JSON.parse(require("fs").readFileSync(process.argv[1], "utf8")).models).join(","))' "$OUT/compare.json")" \
  "the comparison" hold

# --------------------------------------------------------------- 5. stage
stage "$OUT/compare.json"

verdict=$(json_field "$OUT/compare.json" verdict)
# Spend of the runs this invocation made (a reused --head-results dir cost nothing now).
spent=()
[ -z "$HEAD_RESULTS" ] && spent+=("$HEAD_DIR")
[ -n "$PREV_REFRESHED" ] && spent+=("$OUT/prev")
if [ "${#spent[@]}" -gt 0 ]; then
  cost=$(node --input-type=module -e '
    const { loadResultsDir } = await import(process.argv[1]);
    let t = 0;
    for (const d of process.argv.slice(2)) for (const m of Object.values(loadResultsDir(d).models)) t += m.cost_usd;
    console.log(t.toFixed(2));
  ' "$SCRIPT_DIR/results.mjs" "${spent[@]}")
  echo "release-check: estimated eval spend of this check: \$$cost (${spent[*]##*/})"
fi

if [ "$verdict" = regressed ]; then
  if [ -n "$CASE_GLOB" ]; then
    echo "release-check: REGRESSED on a partial run (--case); never a gate"
    exit 0
  fi
  if [ "$GATE" = true ]; then
    # compare.mjs's verdict is the worst model's; split the regressed models
    # into the ones gateModels lists (block) and the rest (warn only).
    read -r gated reported < <(node -e '
      const d = JSON.parse(require("fs").readFileSync(process.argv[1], "utf8"));
      const g = process.argv[2];
      const gates = (m) => g === "*" || g.split(",").includes(m);
      const reg = Object.entries(d.models).filter(([, r]) => r.verdict === "regressed").map(([m]) => m);
      console.log([reg.filter(gates).join(",") || "-", reg.filter((m) => !gates(m)).join(",") || "-"].join(" "));
    ' "$OUT/compare.json" "$GATE_MODELS") || die "cannot read $OUT/compare.json"
    if [ "$reported" != - ]; then
      echo "release-check: WARNING: REGRESSED on $reported; report-only (not in gateModels, quality/release-check.json)" >&2
    fi
    if [ "$gated" != - ]; then
      echo "release-check: REGRESSED on $gated and the gate is on (quality/release-check.json); blocking" >&2
      exit 1
    fi
    echo "release-check: no gating model regressed; not blocking"
    exit 0
  fi
  echo "release-check: REGRESSED; report-only (gate off in quality/release-check.json), the maintainer decides"
  exit 0
fi
echo "release-check: verdict $verdict"
exit 0
