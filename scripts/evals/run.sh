#!/usr/bin/env bash
# Run the behavioural eval suite (evals/) with `claude plugin eval` on the
# maintainer's own Claude Code login. Maintainer tooling: not shipped.
#
# Usage:
#   scripts/evals/run.sh --mode changed|full|screen [--base <git-ref>] [--out <dir>]
#                        [--runs N] [--models sonnet,haiku] [--case <glob>]
#
#   --mode changed  cases whose skill:<name> tags name a skill changed between
#                   --base and HEAD (selection rules: evals/README.md).
#                   Defaults: --runs 1 --models sonnet.
#   --mode screen   the changed cases on --base (a temporary worktree with
#                   HEAD's evals/ copied in) and on HEAD: 2 runs a side, a
#                   third only for a case at 2/2 against 0/2, then a verdict
#                   per case from screen.mjs (better, worse, inconclusive).
#                   --runs N (N >= 2): the fixed N-run A/B instead, no early
#                   stop (--runs 15 is P007's A/B). Default --models sonnet.
#                   Results in <out>/base/ and <out>/head/ (evals/README.md,
#                   "Screen before the 15-run A/B").
#   --mode full     every case. Defaults: --models sonnet,haiku, and each
#                   case's own run count: `runs:` in its prompt.md, else 3
#                   (capability cases set `runs: 1`; evals/README.md).
#   --runs N        run every selected case N times, whatever its `runs:`.
#   --model-tags M=T[,T...]
#                   run model M only on the selected cases that carry at least
#                   one of the tags T; M is skipped when none does. Repeatable.
#                   release-check.sh passes quality/release-check.json
#                   "modelTags" this way.
#   --adaptive-models M[,M...]
#                   full mode, no --runs: run model M's cases once, then run
#                   each regression case whose run failed twice more (3 in
#                   all). release-check.sh passes quality/release-check.json
#                   "adaptiveModels" this way (evals/README.md, "Tiers").
#   --base          default: git merge-base origin/main HEAD (then main).
#   --out           default: .eval-results/<UTC timestamp>-<mode>/
#                   Results land in <out>/<model>/ (full) or
#                   <out>/<model>/<case>/ (changed: one invocation per case).
#   --case          shell glob on case names, applied after selection.
#   --changed-since REF
#                   full mode: run a `capability` or `on-change` case only
#                   when its skill, a _shared file its own files name, its
#                   fixture or its own directory changed since REF (narrower
#                   than --mode changed: see select_changed). Without it, full
#                   runs keep them. release-check.sh passes the previous tag
#                   (#715, #927).
#   --same-workspace FILE
#                   with --changed-since: case names, one per line, whose
#                   fixture workspace the evals/_fixtures/ changes since REF
#                   left as it was. Those changes do not select these cases.
#   --skip-tag T    full mode without --case: leave out the cases tagged T.
#                   release-check.sh passes `capability` when it re-runs the
#                   previous tag (#927).
#   --plugin-dir    plugin under test, default: a snapshot of this repo's
#                   tracked and untracked, not-ignored files (#311). Its evals/
#                   must hold the same cases (release-check.sh copies them in).
#
# Environment:
#   MYSPEC_EVALS_STRICT=1          exit 1 when a case scores below threshold (default: report only)
#   MYSPEC_EVAL_THRESHOLD          case score threshold, default 0.8
#   MYSPEC_EVAL_MAX_COST_USD       cumulative cost ceiling for this whole call, default 2 (changed) / 5 (screen) /
#                                  20 (full, and screen with --runs);
#                                  no invocation starts once it is spent, each gets the remainder as --max-cost-usd
#   MYSPEC_EVAL_DEADLINE_SECONDS   stop launching and kill in-flight invocations after this many seconds (default: none)
#   MYSPEC_EVAL_CONCURRENCY        parallel runs, default 4
#   MYSPEC_EVAL_ABLATION           none (default) | with-without
#   MYSPEC_EVAL_HOLISTIC=1         also grade each run of a case with a holistic.md rubric with one
#                                  judge call (score 0.0-1.0, pass/fail; holistic.mjs, #586).
#                                  Report only: the per-requirement graders still decide the score
#                                  and the exit status. Its calls (~$0.015 each) are outside MYSPEC_EVAL_MAX_COST_USD
#   MYSPEC_EVAL_KEEP_TRACES        failed (default): copy the trace of each run that did not pass to
#                                  <results>/…/traces/ and name it in the summary; all: every run's
#                                  trace, for a passing run to compare (traces.mjs, #712)
#   MYSPEC_EVALS_DRY_RUN=1         print the selection and the commands, run nothing
#   MYSPEC_EVAL_CLAUDE             claude binary, default: claude (tests point it at a stub)
#   MYSPEC_EVAL_PROBE_URL          reachability probe, default $ANTHROPIC_BASE_URL or https://api.anthropic.com
#   CLAUDE_CODE_PROMPT_CACHE_TTL   prompt cache TTL for the runs, default 5m (1h restores Claude Code's subscription default)
#
# Exit status: 0 ran (report only) · 1 below threshold, only when strict ·
#              2 infrastructure error (claude missing, not logged in, API
#                unreachable, bad ref, cost ceiling or deadline hit, a run
#                that ended in an error, eval exit 2)

set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
EVALS_DIR="$REPO_ROOT/evals"
SCRIPT_DIR="$REPO_ROOT/scripts/evals"

die() { echo "evals: $*" >&2; exit 2; }
usage() { awk 'NR > 1 && !/^#/ { exit } NR > 1 { sub(/^# ?/, ""); print }' "${BASH_SOURCE[0]}"; }

MODE="" BASE="" OUT="" RUNS="" MODELS="" CASE_GLOB="" PLUGIN_DIR="$REPO_ROOT" ADAPTIVE="" PLUGIN_DIR_SET="" CHANGED_SINCE="" SKIP_TAG="" SAME_WS_FILE=""
MODEL_TAGS=()   # "<model>=<tag>,<tag>" entries from --model-tags
while [ $# -gt 0 ]; do
  case "$1" in
    --model-tags)
      [[ "${2:-}" =~ ^[A-Za-z0-9._-]+=[A-Za-z0-9:._-]+(,[A-Za-z0-9:._-]+)*$ ]] || { echo "evals: --model-tags needs <model>=<tag>[,<tag>...]" >&2; exit 2; }
      MODEL_TAGS+=("$2"); shift 2 ;;
    --mode) MODE="${2:-}"; shift 2 ;;
    --base) BASE="${2:-}"; shift 2 ;;
    --out) OUT="${2:-}"; shift 2 ;;
    --runs) RUNS="${2:-}"; shift 2 ;;
    --models) MODELS="${2:-}"; shift 2 ;;
    --case) CASE_GLOB="${2:-}"; shift 2 ;;
    --changed-since) CHANGED_SINCE="${2:-}"; shift 2 ;;
    --same-workspace) SAME_WS_FILE="${2:-}"; shift 2 ;;
    --skip-tag)
      [[ "${2:-}" =~ ^[A-Za-z0-9:._-]+$ ]] || { echo "evals: --skip-tag needs one tag" >&2; exit 2; }
      SKIP_TAG="$2"; shift 2 ;;
    --plugin-dir) PLUGIN_DIR="${2:-}"; PLUGIN_DIR_SET=1; shift 2 ;;
    --adaptive-models)
      [[ "${2:-}" =~ ^[A-Za-z0-9._-]+(,[A-Za-z0-9._-]+)*$ ]] || { echo "evals: --adaptive-models needs <model>[,<model>...]" >&2; exit 2; }
      ADAPTIVE="$2"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "evals: unknown argument: $1" >&2; usage >&2; exit 2 ;;
  esac
done

case "$MODE" in
  changed) : "${RUNS:=1}" "${MODELS:=sonnet}" ;;
  full) : "${MODELS:=sonnet,haiku}" ;;   # no --runs: each case's own count
  screen) : "${MODELS:=sonnet}" ;;       # no --runs: 2, then 3 where a large gap is possible
  *) echo "evals: --mode changed|full|screen is required" >&2; usage >&2; exit 2 ;;
esac
case "$RUNS" in *[!0-9]*|0|0*) die "--runs must be a positive integer" ;; esac
if [ "$MODE" = screen ]; then
  [ -z "$PLUGIN_DIR_SET" ] || die "--mode screen runs this repo on --base and on HEAD; --plugin-dir does not apply"
  [ -z "$RUNS" ] || [ "$RUNS" -ge 2 ] || die "--mode screen --runs N needs N >= 2 (one run a side says nothing)"
fi
if [ -n "$CHANGED_SINCE" ]; then
  [ "$MODE" = full ] || die "--changed-since applies to --mode full only"
  git -C "$REPO_ROOT" rev-parse -q --verify "$CHANGED_SINCE^{commit}" >/dev/null || die "--changed-since: no commit $CHANGED_SINCE"
fi
if [ -n "$SAME_WS_FILE" ]; then
  [ -n "$CHANGED_SINCE" ] || die "--same-workspace needs --changed-since"
  [ -f "$SAME_WS_FILE" ] || die "--same-workspace: no file $SAME_WS_FILE"
fi
[ -z "$SKIP_TAG" ] || [ "$MODE" = full ] || die "--skip-tag applies to --mode full only"
# Adaptive runs only replace each case's own run count, so --runs or
# changed mode (which already runs once) switch them off.
if [ -n "$ADAPTIVE" ] && { [ "$MODE" != full ] || [ -n "$RUNS" ]; }; then
  echo "evals: --adaptive-models applies to --mode full without --runs; ignored"
  ADAPTIVE=""
fi
is_adaptive() { case ",$ADAPTIVE," in *",$1,"*) return 0 ;; esac; return 1; }

CLAUDE_BIN="${MYSPEC_EVAL_CLAUDE:-claude}"
THRESHOLD="${MYSPEC_EVAL_THRESHOLD:-0.8}"
CONCURRENCY="${MYSPEC_EVAL_CONCURRENCY:-4}"
ABLATION="${MYSPEC_EVAL_ABLATION:-none}"
# Holistic mode also grades each run's final reply, read from its kept trace
# (holistic.mjs deletes the passed runs' directories once judged).
HOLISTIC=""
[ "${MYSPEC_EVAL_HOLISTIC:-0}" = 1 ] && HOLISTIC=1
case "${MYSPEC_EVAL_KEEP_TRACES:-failed}" in
  failed) TRACES_ALL="" ;;
  all) TRACES_ALL=1 ;;
  *) die "MYSPEC_EVAL_KEEP_TRACES must be failed or all" ;;
esac
case "$MODE" in
  changed) MAX_COST="${MYSPEC_EVAL_MAX_COST_USD:-2}" ;;
  screen) if [ -n "$RUNS" ]; then MAX_COST="${MYSPEC_EVAL_MAX_COST_USD:-20}"; else MAX_COST="${MYSPEC_EVAL_MAX_COST_USD:-5}"; fi ;;
  *) MAX_COST="${MYSPEC_EVAL_MAX_COST_USD:-20}" ;;
esac
DEADLINE="${MYSPEC_EVAL_DEADLINE_SECONDS:-0}"
case "$DEADLINE" in ''|*[!0-9]*) die "MYSPEC_EVAL_DEADLINE_SECONDS must be a whole number of seconds" ;; esac
# A subscription login writes the main conversation's prompt cache with the
# one-hour TTL, billed at 2x input against 1.25x for five minutes. No run lasts
# five minutes, so the hour is never used; cache writes were 62% of a Sonnet
# run's cost (maintainer/research/evals-research-2026-10-07/cost-analysis.md). Only billing
# changes, so results stay comparable with baselines recorded on 1h.
export CLAUDE_CODE_PROMPT_CACHE_TTL="${CLAUDE_CODE_PROMPT_CACHE_TTL:-5m}"
# Tools beyond the read-only set that some case needs: one per line in
# evals/grants.txt, which says why each is there. The release check hashes that
# file, so a grant change re-runs the stored results (#723).
GRANTS_FILE="$EVALS_DIR/grants.txt"
[ -f "$GRANTS_FILE" ] || die "evals/grants.txt is missing: it lists the tools every eval case may use"
ALLOW_TOOLS=()
while IFS= read -r g || [ -n "$g" ]; do
  g="${g#"${g%%[![:space:]]*}"}"; g="${g%"${g##*[![:space:]]}"}"
  case "$g" in ""|"#"*) continue ;; esac
  ALLOW_TOOLS+=("$g")
done < "$GRANTS_FILE"
[ ${#ALLOW_TOOLS[@]} -gt 0 ] || die "evals/grants.txt lists no grant"

# ---------------------------------------------------------------- case index

# All case directories (a directory holding prompt.md or case.yaml).
all_cases() {
  local d
  for d in "$EVALS_DIR"/*/; do
    d="${d%/}"
    [ -f "$d/prompt.md" ] || [ -f "$d/case.yaml" ] || continue
    basename "$d"
  done
}

# Every tag of one case, one per line (the inline `tags: [...]` form the suite
# lint requires).
case_tags() {
  grep -E '^tags:' "$EVALS_DIR/$1/prompt.md" 2>/dev/null | head -1 | sed 's/^tags:[[:space:]]*//' \
    | tr -d '[]"'"'" | tr ',' '\n' | sed 's/^[[:space:]]*//; s/[[:space:]]*$//' | grep -v '^$'
}

# The --model-tags tags for a model, comma-separated; empty when it has none.
model_tags() {
  local e
  for e in ${MODEL_TAGS[@]+"${MODEL_TAGS[@]}"}; do
    if [ "${e%%=*}" = "$1" ]; then echo "${e#*=}"; return; fi
  done
}

# keep_tagged <tags csv>: the case names on stdin that carry one of the tags.
keep_tagged() {
  local c t
  while IFS= read -r c; do
    [ -n "$c" ] || continue
    for t in ${1//,/ }; do
      if case_tags "$c" | grep -qxF -- "$t"; then echo "$c"; break; fi
    done
  done
}

# skill:<name> tags of one case, one per line.
case_skills() {
  cat "$EVALS_DIR/$1/prompt.md" "$EVALS_DIR/$1/case.yaml" 2>/dev/null \
    | grep -E '^tags:' | grep -oE 'skill:[A-Za-z0-9_-]+' | sed 's/^skill://' | sort -u
}

# ------------------------------------------------------------ changed mode

resolve_base() {
  if [ -n "$BASE" ]; then
    git -C "$REPO_ROOT" rev-parse --verify --quiet "$BASE^{commit}" >/dev/null || die "base ref not found: $BASE"
    echo "$BASE"; return
  fi
  local ref mb
  for ref in origin/main main; do
    if mb=$(git -C "$REPO_ROOT" merge-base "$ref" HEAD 2>/dev/null) && [ -n "$mb" ]; then
      echo "$mb"; return
    fi
  done
  die "cannot find a merge base with origin/main or main; pass --base"
}

# case_yaml_at <ref> <path>: a case.yaml without its generated block.
BLOCK_SED='/^# BEGIN project-instructions/,/^# END project-instructions/d'
case_yaml_at() {
  git -C "$REPO_ROOT" show "$1:$2" 2>/dev/null | sed "$BLOCK_SED"
}

# Prints the selected case names, one per line. Rules (evals/README.md):
#   skills/<s>/…                                → cases tagged skill:<s>
#   skills/_shared/<f>                          → cases tagged with any skill whose
#                                                 files mention _shared/<f> (transitively
#                                                 through other _shared files)
#   evals/<case>/…                              → that case
#   evals/_fixtures/<entry>…                    → cases whose files mention <entry>
#   agents/<name>.md, workflows/<name>.js       → cases whose files mention <name>
# With a second argument (--changed-since) the rule is narrower:
#   - a case.yaml whose only change is its generated project-instructions block
#     does not select its case: every edit of an always-loaded rule regenerates
#     the block in every case.yaml (#927)
#   - skills/_shared/<f> selects only the cases whose own files, that block
#     aside, name <f> without its extension
#   - evals/_fixtures/ does not select a case --same-workspace lists
select_changed() {
  local base="$1" strip="${2:-}" changed f skill entry c
  changed=$(git -C "$REPO_ROOT" diff --name-only --no-renames "$base" HEAD) || die "git diff $base HEAD failed"
  local skills="" shared="" fixtures="" named="" stems="" cases="" same_ws=""
  if [ -n "$strip" ] && [ -n "$SAME_WS_FILE" ]; then same_ws=$(tr '\n' ' ' < "$SAME_WS_FILE"); fi
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    case "$f" in
      skills/_shared/*)
        if [ -n "$strip" ]; then entry="${f##*/}"; stems="$stems ${entry%.*}"
        else shared="$shared ${f#skills/_shared/}"; fi ;;
      # A plugin agent or workflow selects the cases that name it, as a fixture does.
      agents/*.md|workflows/*.js) entry="${f##*/}"; named="$named ${entry%.*}" ;;
      skills/*/*) skill="${f#skills/}"; skills="$skills ${skill%%/*}" ;;
    esac
    case "$f" in
      evals/_fixtures/*) entry="${f#evals/_fixtures/}"; fixtures="$fixtures ${entry%%/*}" ;;
      evals/*/case.yaml)
        if [ -z "$strip" ] || [ "$(case_yaml_at "$base" "$f")" != "$(case_yaml_at HEAD "$f")" ]; then
          c="${f#evals/}"; cases="$cases ${c%%/*}"
        fi ;;
      evals/*/*) c="${f#evals/}"; c="${c%%/*}"; cases="$cases $c" ;;
    esac
  done <<< "$changed"

  # _shared closure: a _shared file that references a changed one is changed too.
  if [ -n "$shared" ]; then
    local grew=1 s g
    while [ "$grew" = 1 ]; do
      grew=0
      for g in "$REPO_ROOT"/skills/_shared/*; do
        [ -f "$g" ] || continue
        case " $shared " in *" $(basename "$g") "*) continue ;; esac
        for s in $shared; do
          if grep -qF "_shared/$s" "$g" || grep -qF "($s)" "$g" || grep -qF "./$s" "$g"; then
            shared="$shared $(basename "$g")"; grew=1; break
          fi
        done
      done
    done
    local sd
    for sd in "$REPO_ROOT"/skills/*/; do
      sd="${sd%/}"
      [ "$(basename "$sd")" = _shared ] && continue
      for s in $shared; do
        if grep -rqF "_shared/$s" "$sd"; then skills="$skills $(basename "$sd")"; break; fi
      done
    done
  fi

  local name sk hit entries
  while IFS= read -r name; do
    [ -n "$name" ] || continue
    hit=""
    case " $cases " in *" $name "*) hit=1 ;; esac
    if [ -z "$hit" ] && [ -n "$skills" ]; then
      for sk in $(case_skills "$name"); do
        case " $skills " in *" $sk "*) hit=1; break ;; esac
      done
    fi
    entries="$named"
    case " $same_ws " in *" $name "*) ;; *) entries="$entries $fixtures" ;; esac
    if [ -z "$hit" ]; then
      for entry in $entries; do
        if grep -rqF -- "$entry" "$EVALS_DIR/$name"; then hit=1; break; fi
      done
    fi
    if [ -z "$hit" ]; then
      for entry in $stems; do
        if grep -rqF --exclude=case.yaml -- "$entry" "$EVALS_DIR/$name" \
            || [[ "$(sed "$BLOCK_SED" "$EVALS_DIR/$name/case.yaml" 2>/dev/null)" == *"$entry"* ]]; then hit=1; break; fi
      done
    fi
    if [ -n "$hit" ]; then echo "$name"; fi
  done <<< "$(all_cases)"
  return 0
}

# ------------------------------------------------------------------ running

preflight() {
  command -v "$CLAUDE_BIN" >/dev/null 2>&1 || die "$CLAUDE_BIN is not on PATH; install Claude Code or skip with MYSPEC_SKIP_EVALS=1"
  command -v node >/dev/null 2>&1 || die "node is not on PATH (needed for the summary)"
  local status
  # perl alarm: a portable timeout, so a wedged auth check cannot hang a git hook.
  status=$(perl -e 'alarm shift; exec @ARGV' 20 "$CLAUDE_BIN" auth status --json 2>/dev/null) \
    || die "claude auth status failed or timed out; run: claude auth login"
  printf '%s' "$status" | grep -qE '"loggedIn"[[:space:]]*:[[:space:]]*true' \
    || die "claude is not logged in; run: claude auth login"
  # `auth status` reads local state only, so it passes offline. Without this
  # probe every run would start, fail with "Connection refused" after its
  # retries, and cost minutes before reporting.
  local probe="${MYSPEC_EVAL_PROBE_URL:-${ANTHROPIC_BASE_URL:-https://api.anthropic.com}}" err
  if command -v curl >/dev/null 2>&1; then
    err=$(curl -sS -o /dev/null --max-time 8 "$probe" 2>&1) \
      || die "cannot reach $probe (offline, or proxy down): ${err:-curl failed}"
  fi
}

# Cost so far: agent runs plus judge calls, every arm, every finished invocation.
spent_usd() {
  node -e '
    const fs = require("fs"), path = require("path");
    let t = 0;
    const walk = (d) => { for (const e of fs.readdirSync(d, { withFileTypes: true })) {
      const p = path.join(d, e.name);
      if (e.isDirectory()) walk(p);
      else if (e.name === "aggregate-result.json") {
        try { for (const c of JSON.parse(fs.readFileSync(p, "utf8")).cases ?? [])
          for (const r of Object.values(c.arms ?? {}).flat()) t += (r.costUsd ?? 0) + (r.judgeCostUsd ?? 0);
        } catch {}
      } } };
    walk(process.argv[1]);
    console.log(t.toFixed(4));' "$OUT"
}

# run_eval <output-dir> <model> <max-cost> [--case <glob>] — one `claude plugin eval` invocation.
# Echoes the eval's exit code to <output-dir>/exit-code.
run_eval() {
  local outdir="$1" model="$2" cost="$3" runs="$RUNS" a; shift 3
  # A job's own --runs (an adaptive or infrastructure retry) replaces --runs N.
  for a in "$@"; do [ "$a" = --runs ] && runs=""; done
  mkdir -p "$outdir"
  local cmd=("$CLAUDE_BIN" plugin eval "$PLUGIN_DIR"
    --trust-plugin --scaffold --no-publish
    --model "$model" --judge-model sonnet
    ${runs:+--runs "$runs"} --ablation "$ABLATION" --threshold "$THRESHOLD"
    --concurrency "$CONCURRENCY" --max-cost-usd "$cost"
    --output-dir "$outdir" --report "$outdir/report.html"
    --keep-temp
    "$@"
    --allow-tools "${ALLOW_TOOLS[@]}")
  if [ "${MYSPEC_EVALS_DRY_RUN:-0}" = 1 ]; then
    # One write per line: parallel jobs share stdout and would interleave.
    printf 'dry-run:%s\n' "$(printf ' %q' "${cmd[@]}")"
    echo 0 > "$outdir/exit-code"
    return 0
  fi
  "${cmd[@]}" < /dev/null > "$outdir/eval.log" 2>&1
  echo $? > "$outdir/exit-code"
}

# Map one invocation's exit code to ours: 0 fine, 1 below threshold, 2 infra.
classify() {
  local outdir="$1" rc
  rc=$(cat "$outdir/exit-code" 2>/dev/null || echo 2)
  case "$rc" in
    0) echo 0 ;;
    # Exit 1 also covers a case file that failed to load, no cases found,
    # an untrusted directory or a bad option; only a written, loadable
    # result means "below threshold".
    1) if [ -f "$outdir/aggregate-result.json" ] \
          && ! grep -qiE 'failed to load|no eval cases found|not a trusted|unknown option|invalid' "$outdir/eval.log" 2>/dev/null; then
         echo 1
       else
         echo 2
       fi ;;
    *) echo 2 ;;
  esac
}

# ------------------------------------------------------------------ main

cd "$REPO_ROOT" || die "cannot cd to $REPO_ROOT"

if [ "$MODE" = changed ] || [ "$MODE" = screen ]; then
  base=$(resolve_base) || exit 2
  selected=$(select_changed "$base") || exit 2
else
  selected=$(all_cases)
fi
if [ -n "$CASE_GLOB" ]; then
  filtered=""
  while IFS= read -r c; do
    # shellcheck disable=SC2053 # the glob is intentional
    [ -n "$c" ] && [[ "$c" == $CASE_GLOB ]] && filtered="$filtered$c"$'\n'
  done <<< "$selected"
  selected="${filtered%$'\n'}"
fi
# Cases a run without --case leaves out. The plugin copy plugin eval reads
# drops their case.yaml and prompt.md too, so no tag filter can bring them back.
# - `manual` (#714): measures something a maintainer checks by hand, so no
#   full run, changed run or release check pays for it.
# - `capability` and `on-change`, with --changed-since: its inputs did not
#   change (#715, #927). Neither gates a release.
# - the --skip-tag cases.
skipped=""
skip_cases() {  # skip_cases <cases> <message>
  [ -n "$1" ] || return 0
  selected=$(printf '%s\n' "$selected" | grep -vxF -- "$1")
  skipped="$skipped$1"$'\n'
  echo "evals: skipped $(printf '%s\n' "$1" | grep -c .) $2: $(printf '%s\n' "$1" | paste -sd ' ' -) (run one with --case)"
}
if [ -z "$CASE_GLOB" ] && [ -n "$selected" ]; then
  skip_cases "$(printf '%s\n' "$selected" | keep_tagged manual)" "manual case(s)"
  if [ -n "$SKIP_TAG" ] && [ -n "$selected" ]; then
    skip_cases "$(printf '%s\n' "$selected" | keep_tagged "$SKIP_TAG")" "$SKIP_TAG case(s)"
  fi
  if [ -n "$CHANGED_SINCE" ] && [ -n "$selected" ]; then
    onchange=$(printf '%s\n' "$selected" | keep_tagged capability,on-change)
    if [ -n "$onchange" ]; then
      changed_cases=$(select_changed "$CHANGED_SINCE" strip) || exit 2
      skip_cases "$(printf '%s\n' "$onchange" | grep -vxF -- "${changed_cases:-$'\n'}")" "capability or on-change case(s) unchanged since $CHANGED_SINCE"
    fi
  fi
fi

if [ -z "$selected" ]; then
  if [ "$MODE" != full ]; then
    echo "evals: no eval cases cover the skills changed since ${base:0:12}${CASE_GLOB:+ and match --case $CASE_GLOB}; nothing to run."
  else
    echo "evals: no eval cases match${CASE_GLOB:+ --case $CASE_GLOB}; nothing to run."
  fi
  exit 0
fi

n=$(printf '%s\n' "$selected" | grep -c .)
runs_label="${RUNS:-per-case}"
[ "$MODE" = screen ] && [ -z "$RUNS" ] && runs_label="2-3"
echo "evals: mode=$MODE runs=$runs_label models=$MODELS ablation=$ABLATION cases=$n${base:+ base=${base:0:12}}"
printf '  %s\n' $selected

if [ "${MYSPEC_EVALS_DRY_RUN:-0}" != 1 ]; then preflight; fi

# The pid suffix keeps two runs started in the same second apart.
[ -n "$OUT" ] || OUT="$REPO_ROOT/.eval-results/$(date -u +%Y%m%dT%H%M%SZ)-$MODE-$$"
mkdir -p "$OUT" || die "cannot create $OUT"
echo "evals: results in $OUT"

worst=0
note() { if [ "$1" -gt "$worst" ]; then worst="$1"; fi; }

# ------------------------------------------------------------ screen mode
# Both sides run through this script in full mode on the selected cases: HEAD
# from its snapshot, the base from a temporary worktree of $base with HEAD's
# evals/ copied in (same cases, old plugin), as release-check.sh builds the
# previous tag. Rules and verdicts: screen.mjs.
if [ "$MODE" = screen ]; then
  DRY="${MYSPEC_EVALS_DRY_RUN:-0}"
  base=$(git -C "$REPO_ROOT" rev-parse --verify --quiet "$base^{commit}") || die "base ref not found"
  WT="" WT_PARENT="" SIDE_PIDS=""
  screen_cleanup() {
    local p
    for p in $SIDE_PIDS; do kill -TERM -- "-$p" 2>/dev/null || kill -TERM "$p" 2>/dev/null; done
    if [ -n "$WT" ] && [ "$DRY" != 1 ]; then
      git -C "$REPO_ROOT" worktree remove --force "$WT" >/dev/null 2>&1
      git -C "$REPO_ROOT" worktree prune >/dev/null 2>&1
    fi
    [ -z "$WT_PARENT" ] || rm -rf "$WT_PARENT"
    WT="" WT_PARENT=""
  }
  trap screen_cleanup EXIT
  trap 'screen_cleanup; exit 2' INT TERM HUP
  if [ "$DRY" = 1 ]; then
    WT="<temporary worktree of base ${base:0:12}>"
  else
    WT_PARENT=$(mktemp -d "${TMPDIR:-/tmp}/myspec-eval-screen.XXXXXX") || die "mktemp failed"
    WT="$WT_PARENT/base"
    git -C "$REPO_ROOT" worktree add --detach --quiet "$WT" "$base" >/dev/null 2>&1 || { WT=""; die "git worktree add $base failed"; }
    rm -rf "$WT/evals" && cp -R "$EVALS_DIR" "$WT/evals" && rm -rf "$WT/evals/results" \
      || die "cannot copy evals/ into the base worktree"
  fi
  echo "evals: screen: base ${base:0:12} in $WT, HEAD from a snapshot of this checkout"
  side_args=()
  for e in ${MODEL_TAGS[@]+"${MODEL_TAGS[@]}"}; do side_args+=(--model-tags "$e"); done

  # screen_round <round> <runs> <models> <case glob>: both sides at once, each
  # with half of what is left of the cost ceiling. Their output goes to
  # <out>/<side>/<round>.log; a dry run prints it.
  screen_round() {
    local round="$1" runs="$2" models="$3" glob="$4" left half side pid rc secs=0
    # The deadline covers the whole screen: each side gets the time left.
    if [ "$DEADLINE" -gt 0 ]; then
      secs=$(( DEADLINE - ($(date +%s) - screen_started) ))
      if [ "$secs" -le 0 ]; then echo "evals: deadline of ${DEADLINE}s reached; $round not started" >&2; note 2; return; fi
    fi
    if [ "$DRY" = 1 ]; then left="$MAX_COST"; else left=$(spent_usd); left=$(LC_ALL=C awk -v cap="$MAX_COST" -v s="$left" 'BEGIN { printf "%.4f", cap - s }'); fi
    if LC_ALL=C awk -v l="$left" 'BEGIN { exit !(l <= 0) }'; then echo "evals: cost ceiling \$$MAX_COST reached; $round not started" >&2; note 2; return; fi
    half=$(LC_ALL=C awk -v l="$left" 'BEGIN { printf "%.4f", l / 2 }')
    SIDE_PIDS=""
    for side in base head; do
      mkdir -p "$OUT/$side"
      pd=()
      [ "$side" = base ] && pd=(--plugin-dir "$WT")
      set -m
      MYSPEC_EVALS_STRICT=0 MYSPEC_EVAL_MAX_COST_USD="$half" MYSPEC_EVAL_DEADLINE_SECONDS="$secs" "$SCRIPT_DIR/run.sh" --mode full --runs "$runs" \
        --models "$models" --case "$glob" --out "$OUT/$side/$round" \
        ${side_args[@]+"${side_args[@]}"} ${pd[@]+"${pd[@]}"} > "$OUT/$side/$round.log" 2>&1 &
      SIDE_PIDS="$SIDE_PIDS $!"
      set +m
    done
    for pid in $SIDE_PIDS; do wait "$pid"; rc=$?; [ "$rc" = 0 ] || note 2; done
    SIDE_PIDS=""
    for side in base head; do
      if [ "$DRY" = 1 ]; then sed "s/^/  $side: /" "$OUT/$side/$round.log"
      elif ! grep -q . <(find "$OUT/$side/$round" -name aggregate-result.json 2>/dev/null); then
        echo "evals: screen: $side $round wrote no result; last lines of $OUT/$side/$round.log:" >&2
        tail -5 "$OUT/$side/$round.log" >&2
      fi
    done
  }

  screen_started=$(date +%s)
  names_glob() { local g; g=$(printf '%s\n' "$@" | grep . | sort -u | paste -sd'|' -); case "$g" in *'|'*) echo "@($g)" ;; *) echo "$g" ;; esac; }
  # shellcheck disable=SC2086 # one case name per word
  screen_round round1 "${RUNS:-2}" "$MODELS" "$(names_glob $selected)"
  if [ "$DRY" = 1 ]; then
    [ -n "$RUNS" ] || echo "dry-run: then a third run a side for each case at 2/2 against 0/2"
    exit 0
  fi
  # Round 2 runs even after an error elsewhere: a case at 2/2 against 0/2 is
  # the strongest signal a screen finds. One round per model, each its own dir.
  if [ -z "$RUNS" ]; then
    next=$(node "$SCRIPT_DIR/screen.mjs" next "$OUT/base" "$OUT/head") || note 2
    for model in $(printf '%s\n' "$next" | cut -f1 | grep . | sort -u); do
      # shellcheck disable=SC2046 # one case name per word
      cases=$(names_glob $(printf '%s\n' "$next" | awk -F'\t' -v m="$model" '$1 == m { print $2 }'))
      echo "evals: screen: $model: 2/2 against 0/2 on $cases; a third run a side"
      screen_round "round2-$model" 1 "$model" "$cases"
    done
  fi
  report_args=(--base-label "base ${base:0:12}" --rerun-args "--base ${base:0:12}")
  [ -n "$RUNS" ] && report_args+=(--fixed)
  echo
  node "$SCRIPT_DIR/screen.mjs" report "$OUT/base" "$OUT/head" "${report_args[@]}"
  rc=$?
  if [ "$rc" = 2 ]; then note 2; fi
  if [ "$worst" -ge 2 ]; then
    echo "evals: infrastructure error in the screen; read $OUT/base/*.log and $OUT/head/*.log" >&2; exit 2
  fi
  if [ "$rc" = 1 ] && [ "${MYSPEC_EVALS_STRICT:-0}" = 1 ]; then echo "evals: HEAD is worse on a case (MYSPEC_EVALS_STRICT=1)" >&2; exit 1; fi
  exit 0
fi

# The plugin under test is a copy of this repo's tracked and untracked,
# not-ignored files, never the working tree itself (#311): `claude plugin
# eval` refuses a directory of more than 20000 entries, and ignored local
# state (.claude/worktrees/ from agent sessions, .eval-results/) grows past
# that. Uncommitted edits are kept, so a local run still evaluates them.
SNAPSHOT=""
cleanup_snapshot() { [ -z "$SNAPSHOT" ] || rm -rf "$SNAPSHOT"; }
# stop_running: stop the in-flight invocations and wait for them; each writes
# its result on SIGTERM. Used at the deadline and by the exit trap. Only the
# job's children (claude plugin eval) get TERM: the job's subshell then exits
# once its child has written the result, so waiting on it waits for the write.
stop_running() {
  local entry
  for entry in ${running:-}; do pkill -TERM -P "${entry%%:*}" 2>/dev/null; done
  for entry in ${running:-}; do
    wait "${entry%%:*}" 2>/dev/null
    echo 143 > "${entry#*:}/exit-code" 2>/dev/null
  done
  running=""
}

# Also on an interrupt: stop the in-flight invocations, keep the traces of the
# runs that wrote a result and delete their kept directories (#712). Safe after
# the normal pass below.
cleanup_run() {
  stop_running   # background jobs ignore SIGINT; stop them before copying
  [ "${MYSPEC_EVALS_DRY_RUN:-0}" = 1 ] || node "$SCRIPT_DIR/traces.mjs" keep "$OUT" ${TRACES_ALL:+--all} >/dev/null 2>&1
  cleanup_snapshot
}
trap cleanup_run EXIT
trap 'cleanup_run; exit 2' INT TERM HUP
# A copy of the plugin: always for this repo (#311), and for a --plugin-dir
# when cases are skipped, so their files can go without touching it.
if [ "$PLUGIN_DIR" = "$REPO_ROOT" ] || [ -n "$skipped" ]; then
  src="$PLUGIN_DIR"
  SNAPSHOT=$(mktemp -d "${TMPDIR:-/tmp}/myspec-eval-plugin.XXXXXX") || die "cannot create a plugin snapshot directory"
  # git ls-files only for this repo: a --plugin-dir its enclosing repo ignores
  # would copy as nothing.
  if [ "$src" = "$REPO_ROOT" ]; then
    git -C "$src" ls-files -z --cached --others --exclude-standard \
      | (cd "$src" && while IFS= read -r -d '' f; do { [ -e "$f" ] || [ -L "$f" ]; } && printf '%s\0' "$f"; done) \
      | (cd "$src" && tar --null -T - -cf -) | (cd "$SNAPSHOT" && tar -xf -) \
      || die "cannot copy the plugin to $SNAPSHOT"
  else
    cp -R "$src/." "$SNAPSHOT" || die "cannot copy the plugin to $SNAPSHOT"
  fi
  PLUGIN_DIR="$SNAPSHOT"
  while IFS= read -r c; do
    # Only the files that make it a case: another case's fixture may build on
    # this one's.
    [ -n "$c" ] && rm -f "${SNAPSHOT:?}/evals/$c/case.yaml" "$SNAPSHOT/evals/$c/prompt.md"
  done <<< "$skipped"
fi
# Where the plugin is loaded from (#713), for release-check.sh --head-results.
(cd "$PLUGIN_DIR" && pwd -P) > "$OUT/plugin-dir" || die "cannot resolve $PLUGIN_DIR"

# Jobs, one per line: <output-dir>|<model>|<case glob or empty>.
# `claude plugin eval --case` takes one glob, so --mode changed runs one
# invocation per case, $CONCURRENCY at a time; --mode full runs one
# invocation per model, one after the other (each parallelises its own runs).
# A model with --model-tags gets only the selected cases carrying one of its
# tags: in full mode through `--tag` (claude plugin eval ORs repeated tags and
# ANDs them with --case), in changed mode by dropping the other cases.
# A fifth field, when set, is the job's --runs: 1 for an adaptive model's first
# pass, 2 for its retries (each case's own count otherwise).
# Full mode with --case runs each matched case by its own name, one after the
# other: the glob was already applied above, and handing it on would split a
# job line at a `|` in it and depend on claude plugin eval's glob syntax.
jobs_list=""
IFS=',' read -r -a model_list <<< "$MODELS"
for model in "${model_list[@]}"; do
  [ -n "$model" ] || continue
  tags=$(model_tags "$model") mine="$selected"
  if [ -n "$tags" ]; then
    mine=$(printf '%s\n' "$selected" | keep_tagged "$tags")
    if [ -z "$mine" ]; then echo "evals: $model: no selected case is tagged ${tags//,/ or }; skipped"; continue; fi
    echo "evals: $model: only cases tagged ${tags//,/ or } ($(printf '%s\n' "$mine" | grep -c .) of $n)"
  fi
  if [ "$MODE" = full ]; then
    j_runs=""
    if is_adaptive "$model"; then j_runs=1; echo "evals: $model: adaptive, each case once, then twice more for a failed regression case"; fi
    if [ -n "$CASE_GLOB" ]; then
      while IFS= read -r c; do
        [ -n "$c" ] && jobs_list="$jobs_list$OUT/$model/$c|$model|$c||$j_runs"$'\n'
      done <<< "$mine"
    else
      jobs_list="$jobs_list$OUT/$model|$model||$tags|$j_runs"$'\n'
    fi
  else
    while IFS= read -r c; do
      [ -n "$c" ] && jobs_list="$jobs_list$OUT/$model/$c|$model|$c||"$'\n'
    done <<< "$mine"
  fi
done
if [ -z "$jobs_list" ]; then echo "evals: no model has a case to run; nothing to run."; exit 0; fi
# fit_slots <runs per job>: how many jobs may run at once so that no more than
# $CONCURRENCY runs are in flight, at least one job.
fit_slots() {
  slots=$((CONCURRENCY / $1))
  if [ "$slots" -lt 1 ]; then slots=1; fi
}
# Full mode runs its jobs one after the other, each parallel inside. Both models
# at once slowed each Sonnet run by 43%, towards its timeout (#927), and jobs
# that start together each get the whole remaining cost ceiling.
if [ "$MODE" = full ]; then slots=1; else slots="$CONCURRENCY"; fi

started=$(date +%s)
stopped=""   # why no further invocation was launched
all_jobs=""  # every job of every pass, for the exit-code roll-up

# run_jobs: launch $jobs_list, $slots at a time, within the cost ceiling and deadline.
run_jobs() {
running=""   # "pid:outdir pid:outdir …"
launched=0
total=$(printf '%s' "$jobs_list" | grep -c .)
all_jobs="$all_jobs$jobs_list"
while :; do
  still="" n_running=0
  for entry in $running; do
    if kill -0 "${entry%%:*}" 2>/dev/null; then still="$still $entry"; n_running=$((n_running + 1)); else wait "${entry%%:*}" 2>/dev/null; fi
  done
  running="$still"
  if [ "$DEADLINE" -gt 0 ] && [ $(( $(date +%s) - started )) -ge "$DEADLINE" ] && [ -z "$stopped" ]; then
    stopped="deadline of ${DEADLINE}s reached"
    stop_running
    n_running=0
  fi
  while [ -z "$stopped" ] && [ "$launched" -lt "$total" ] && [ "$n_running" -lt "$slots" ]; do
    if [ "${MYSPEC_EVALS_DRY_RUN:-0}" = 1 ]; then left="$MAX_COST"; else
      left=$(LC_ALL=C awk -v cap="$MAX_COST" -v s="$(spent_usd)" 'BEGIN { printf "%.4f", cap - s }')
    fi
    if LC_ALL=C awk -v l="$left" 'BEGIN { exit !(l <= 0) }'; then stopped="cost ceiling \$$MAX_COST reached"; break; fi
    job=$(printf '%s' "$jobs_list" | sed -n "$((launched + 1))p")
    IFS='|' read -r j_out j_model j_case j_tags j_runs <<< "$job"
    tag_args=()
    for t in ${j_tags//,/ }; do tag_args+=(--tag "$t"); done
    run_eval "$j_out" "$j_model" "$left" ${j_case:+--case "$j_case"} ${tag_args[@]+"${tag_args[@]}"} ${j_runs:+--runs "$j_runs"} &
    running="$running $!:$j_out"
    launched=$((launched + 1)); n_running=$((n_running + 1))
  done
  if [ -z "$running" ] && { [ -n "$stopped" ] || [ "$launched" -ge "$total" ]; }; then break; fi
  # Poll fast: a finished job frees its slot at once. bash 3.2 has no `wait -n`.
  sleep 0.1
done
if [ -n "$stopped" ]; then
  echo "evals: $stopped; $((total - launched)) of $total invocation(s) not started, in-flight ones stopped" >&2
  note 2
fi
}

# failed_regression_cases <results dir>: the regression cases (no capability
# tag) in which no run passed, one per line. A run that ended in an error other
# than the max_turns cap counts as not passed, as results.mjs drops it.
failed_regression_cases() {
  local c
  node --input-type=module -e '
    import fs from "node:fs";
    const { runPassed } = await import(process.argv[1]);
    const doc = JSON.parse(fs.readFileSync(process.argv[2], "utf8"));
    for (const c of doc.cases ?? []) {
      const runs = (c.arms?.with ?? []).filter((r) => !r.error || /maximum number of turns/i.test(String(r.error)));
      if (!runs.some(runPassed)) console.log(c.name);
    }' "$SCRIPT_DIR/results.mjs" "$1/aggregate-result.json" 2>/dev/null \
    | while IFS= read -r c; do
        case_tags "$c" | grep -qxE 'capability|manual' || echo "$c"
      done
}

run_jobs

# Adaptive retry pass: twice more for each regression case whose single run
# failed, one invocation per case (--case takes one glob), $CONCURRENCY at a time.
if [ -n "$ADAPTIVE" ] && [ -z "$stopped" ]; then
  first_pass="$jobs_list" jobs_list=""
  while IFS='|' read -r j_out j_model _ _ j_runs; do
    [ "$j_runs" = 1 ] || continue
    if [ "${MYSPEC_EVALS_DRY_RUN:-0}" = 1 ]; then echo "dry-run: $j_model: retry each failed regression case with --runs 2"; continue; fi
    [ -f "$j_out/aggregate-result.json" ] || continue
    retry=$(failed_regression_cases "$j_out")
    if [ -z "$retry" ]; then echo "evals: $j_model: every regression case passed its run; no retries"; continue; fi
    echo "evals: $j_model: retrying $(printf '%s\n' "$retry" | grep -c .) failed regression case(s): $(printf '%s' "$retry" | tr '\n' ' ')"
    while IFS= read -r c; do
      [ -n "$c" ] && jobs_list="$jobs_list$j_out/retry/$c|$j_model|$c||2"$'\n'
    done <<< "$retry"
  done <<< "$first_pass"
  if [ -n "$jobs_list" ]; then fit_slots 2; run_jobs; fi
fi

# errored_cases <results dir>: "<case>\t<n>" for each case with n with-arm runs
# that ended in an error other than the max_turns cap.
errored_cases() {
  # shellcheck disable=SC2016 # a JavaScript template literal, not shell
  node --input-type=module -e '
    import fs from "node:fs";
    const { BENIGN_ERROR_RE } = await import(process.argv[1]);
    const doc = JSON.parse(fs.readFileSync(process.argv[2], "utf8"));
    for (const c of doc.cases ?? []) {
      const n = (c.arms?.with ?? []).filter((r) => r.error && !BENIGN_ERROR_RE.test(String(r.error))).length;
      if (n) console.log(`${c.name}\t${n}`);
    }' "$SCRIPT_DIR/results.mjs" "$1/aggregate-result.json" 2>/dev/null
}

# Infrastructure retry, once: a run that ended in an error (a Claude Code
# sandbox check, an API hiccup) is run again as often as it errored, so one
# such run does not leave the whole call without a verdict. The retry lands in
# <job>/infra-retry/<case>; summary.mjs counts the error as infrastructure only
# when its retry did not replace it, and results.mjs drops errored runs anyway.
if [ -z "$stopped" ] && [ "${MYSPEC_EVALS_DRY_RUN:-0}" != 1 ]; then
  jobs_list=""
  while IFS='|' read -r j_out j_model _ _ _; do
    [ -n "$j_out" ] && [ -f "$j_out/aggregate-result.json" ] || continue
    while IFS=$'\t' read -r c k; do
      [ -n "$c" ] && jobs_list="$jobs_list$j_out/infra-retry/$c|$j_model|$c||$k"$'\n'
    done < <(errored_cases "$j_out")
  done <<< "$all_jobs"
  if [ -n "$jobs_list" ]; then
    echo "evals: retrying $(printf '%s' "$jobs_list" | grep -c .) case(s) with runs that ended in an error: $(printf '%s' "$jobs_list" | cut -d'|' -f3 | tr '\n' ' ')"
    fit_slots "$(printf '%s' "$jobs_list" | cut -d'|' -f5 | sort -n | tail -1)"; run_jobs
  fi
fi

# A job adds only its infrastructure failures here. Its own exit 1 (below
# threshold) can come from an errored run the infra retry replaced, so the
# scores' verdict is summary.mjs's, which reads the retried runs too.
while IFS='|' read -r j_out _ _ _ _; do
  [ -n "$j_out" ] && [ -f "$j_out/exit-code" ] && [ "$(classify "$j_out")" = 2 ] && note 2
done <<< "$all_jobs"

if [ "${MYSPEC_EVALS_DRY_RUN:-0}" = 1 ]; then exit 0; fi

# Every run keeps its directory (--keep-temp, run_eval). Copy the traces of the
# runs that did not pass into $OUT, then delete the directories (#712);
# holistic mode leaves the passed ones for its judge.
node "$SCRIPT_DIR/traces.mjs" keep "$OUT" ${HOLISTIC:+--leave-passed} ${TRACES_ALL:+--all} || echo "evals: keeping traces failed (report only)" >&2

node "$SCRIPT_DIR/summary.mjs" "$OUT" "$THRESHOLD"
note "$?"

# Report only: a failed judge call or report warns and leaves the exit status
# to the per-requirement graders.
if [ -n "$HOLISTIC" ]; then
  echo
  node "$SCRIPT_DIR/holistic.mjs" judge "$OUT" || echo "evals: holistic judge: a call failed; see holistic.json (report only)" >&2
  node "$SCRIPT_DIR/holistic.mjs" report "$OUT" || echo "evals: holistic report failed (report only)" >&2
fi

for f in $(find "$OUT" -name exit-code 2>/dev/null); do
  rc=$(cat "$f")
  if [ "$rc" != 0 ] && [ "$(classify "$(dirname "$f")")" = 2 ]; then
    echo "evals: claude plugin eval exited $rc in ${f%/exit-code}; last lines of its log:" >&2
    grep -viE 'licen[cs]e' "$(dirname "$f")/eval.log" 2>/dev/null | tail -5 >&2
  fi
done

case "$worst" in
  0) exit 0 ;;
  1) if [ "${MYSPEC_EVALS_STRICT:-0}" = 1 ]; then
       echo "evals: below threshold $THRESHOLD (MYSPEC_EVALS_STRICT=1)" >&2; exit 1
     fi
     echo "evals: below threshold $THRESHOLD; report only (set MYSPEC_EVALS_STRICT=1 to fail)"; exit 0 ;;
  *) echo "evals: infrastructure error; scores above are not a verdict on the plugin" >&2; exit 2 ;;
esac
