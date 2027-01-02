#!/usr/bin/env bash
# Deterministic tests for the eval tooling: case selection in
# scripts/evals/run.sh --mode changed, its exit-code contract, the
# .githooks/pre-push ref parsing, and a lint of the real evals/ suite.
#
# No model calls: `claude` is a stub (MYSPEC_EVAL_CLAUDE) that records its
# arguments and writes a canned aggregate-result.json.
#
# Usage: scripts/tests/eval-select.test.sh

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
expect_lacks() { if grep -qF -- "$3" <<< "$2"; then nok "$1" "unexpected [$3] in:"$'\n'"$2"; else ok "$1"; fi; }

# ------------------------------------------------------------ stub claude

STUB="$TMP/stub-claude"
STUB_LOG="$TMP/stub.log"
cat > "$STUB" <<'SH'
#!/usr/bin/env bash
echo "$*" >> "$STUB_LOG"
if [ "${1:-} ${2:-}" = "auth status" ]; then
  printf '{"loggedIn": %s}\n' "${STUB_LOGGED_IN:-true}"
  exit 0
fi
if [ "${1:-} ${2:-}" = "plugin eval" ]; then
  # Which cases the plugin copy holds: run.sh leaves skipped ones out (#715).
  # As plugin eval does, a directory is a case when it has a case.yaml or prompt.md.
  if [ -d "${3:-}/evals" ]; then
    held=$(cd "$3/evals" && for e in [!_]*; do
      { [ ! -d "$e" ] || [ -f "$e/case.yaml" ] || [ -f "$e/prompt.md" ]; } && printf '%s ' "$e"
    done)
    echo "plugin-evals: $held" >> "$STUB_LOG"
    echo "plugin-fixtures: $(cd "$3/evals" && printf '%s ' */fixture.sh)" >> "$STUB_LOG"
  fi
  [ -n "${STUB_SLEEP:-}" ] && sleep "$STUB_SLEEP"
  out="" case_name="all" model="-"
  while [ $# -gt 0 ]; do
    case "$1" in
      --output-dir) out="$2"; shift ;;
      --case) case_name="$2"; shift ;;
      --model) model="$2"; shift ;;
    esac
    shift
  done
  if [ "${STUB_WRITE:-1}" = 1 ]; then
    mkdir -p "$out"
    cat > "$out/aggregate-result.json" <<JSON
{"schemaVersion":1,"costUsd":0.01,"durationSeconds":3,"partial":${STUB_PARTIAL:-false},
 "suite":{"modelOverride":"$model"},
 "cases":[{"name":"$case_name",
   "graders":[{"name":"right-skill","type":"tool_used","config":{"tool":"Skill"}},
              {"name":"wrong-skill","type":"tool_used","config":{"tool":"Skill","min":0,"max":0}}],
   "aggregates":{"score":${STUB_SCORE:-1}},
   "arms":{"with":[{"score":${STUB_SCORE:-1},"costUsd":${STUB_COST:-0.01},"judgeCostUsd":0,"durationSeconds":3,"error":${STUB_ERROR:-null},
     "graders":[{"name":"right-skill","passed":true},{"name":"wrong-skill","passed":true}]}]}}]}
JSON
  fi
  [ -n "${STUB_STDERR:-}" ] && echo "$STUB_STDERR" >&2
  exit "${STUB_EXIT:-0}"
fi
exit 0
SH
chmod +x "$STUB"
export STUB_LOG MYSPEC_EVAL_CLAUDE="$STUB"
unset MYSPEC_EVALS_STRICT MYSPEC_SKIP_EVALS MYSPEC_EVALS_DRY_RUN MYSPEC_EVAL_THRESHOLD \
  MYSPEC_EVAL_DEADLINE_SECONDS MYSPEC_EVAL_MAX_COST_USD MYSPEC_EVAL_CONCURRENCY CLAUDECODE MYSPEC_EVALS_IN_AGENT
# The reachability probe must not touch the network in tests.
export MYSPEC_EVAL_PROBE_URL="file:///dev/null"

# ------------------------------------------------------- synthetic repo

ORIGIN="$TMP/origin.git"
REPO="$TMP/repo"
mkdir -p "$REPO"
cd "$REPO" || exit 1
git init -q -b main .
git config user.email t@t
git config user.name t
git config commit.gpgsign false

mkdir -p scripts/evals .githooks
cp "$SRC_ROOT/scripts/evals/run.sh" "$SRC_ROOT/scripts/evals/summary.mjs" scripts/evals/
cp "$SRC_ROOT/.githooks/pre-push" .githooks/pre-push
chmod +x scripts/evals/run.sh .githooks/pre-push

mkdir -p skills/alpha skills/beta skills/gamma skills/delta skills/_shared \
  evals/_fixtures/fx-billing evals/case-alpha evals/case-beta evals/case-alpha-gamma evals/case-manual evals/case-onchange
echo "see [conv](../_shared/outer.md)" > skills/beta/SKILL.md
echo "alpha" > skills/alpha/SKILL.md
echo "delta" > skills/delta/SKILL.md
echo "uses _shared/a-top.md" > skills/gamma/SKILL.md
echo "see _shared/mid.md" > skills/_shared/a-top.md
echo "see _shared/zz-deep.md" > skills/_shared/mid.md
echo "deepest" > skills/_shared/zz-deep.md
echo "see [inner](inner.md) and _shared/inner.md" > skills/_shared/outer.md
echo "inner rules" > skills/_shared/inner.md
echo "orphan shared" > skills/_shared/unused.md
printf '#!/usr/bin/env bash\necho lib\n' > evals/_fixtures/lib.sh
echo data > evals/_fixtures/fx-billing/data.txt
mkcase() {  # mkcase <name> <tags> <fixture body>
  printf -- '---\ntags: [%s]\n---\n\nprompt\n' "$2" > "evals/$1/prompt.md"
  printf 'schema_version: "1.1"\nname: %s\ncontext:\n  scaffold_script: fixture.sh\n' "$1" > "evals/$1/case.yaml"
  printf '#!/usr/bin/env bash\n. ../_fixtures/lib.sh\n%s\n' "$3" > "evals/$1/fixture.sh"
}
mkcase case-alpha "skill:alpha, trigger, regression" ":"
mkcase case-beta "skill:beta, trigger, regression" "copy_tree fx-billing"
mkcase case-alpha-gamma "skill:alpha, skill:gamma, near-miss, regression" ":"
mkcase case-manual "skill:alpha, manual" ":"   # #714: runs only when --case names it
# #715: in a full run with --changed-since, runs only when its inputs changed.
printf -- '---\ntags: [skill:delta, capability, on-change]\n---\n\nprompt\n' > evals/case-onchange/prompt.md
printf 'schema_version: "1.1"\nname: case-onchange\n' > evals/case-onchange/case.yaml
printf '# grant comment\n\nWrite\nBash(git probe-marker:*)\n' > evals/grants.txt
echo readme > README.md
git add -A
git commit -qm base
git clone -q --bare . "$ORIGIN"
git remote add origin "$ORIGIN"
git fetch -q origin

RUN="$REPO/scripts/evals/run.sh"
BASE=$(git rev-parse HEAD)

# selected <branch> <files...>: commit edits on a fresh branch off main and
# print the sorted case list run.sh selects (dry run).
selected() {
  local branch="$1"; shift
  git checkout -q -B "$branch" main
  local f
  for f in "$@"; do mkdir -p "$(dirname "$f")"; echo "change $branch" >> "$f"; done
  git add -A
  git commit -qm "change $branch"
  MYSPEC_EVALS_DRY_RUN=1 "$RUN" --mode changed --out "$TMP/out-$branch" 2>&1 \
    | sed -n 's/^  \([a-z].*\)$/\1/p' | grep -v '^dry-run' | sort | tr '\n' ' ' | sed 's/ $//'
}

if part 1; then
echo "# case selection (changed mode)"
expect_eq "skill change selects the cases tagged with it" \
  "$(selected s1 skills/alpha/SKILL.md)" "case-alpha case-alpha-gamma"
expect_eq "_shared change selects cases of skills that reference it" \
  "$(selected s3 skills/_shared/outer.md)" "case-beta"
expect_eq "_shared change propagates through another _shared file" \
  "$(selected s4 skills/_shared/inner.md)" "case-beta"
expect_eq "_shared change propagates through two _shared files, any order" \
  "$(selected s4b skills/_shared/zz-deep.md)" "case-alpha-gamma"
expect_eq "_shared file no skill references selects nothing" \
  "$(selected s5 skills/_shared/unused.md)" ""
expect_eq "fixture entry selects the cases that mention it" \
  "$(selected s6 evals/_fixtures/fx-billing/data.txt)" "case-beta"
expect_eq "shared fixture library selects every case that sources it" \
  "$(selected s7 evals/_fixtures/lib.sh)" "case-alpha case-alpha-gamma case-beta"
expect_eq "editing a case selects that case" \
  "$(selected s8 evals/case-alpha-gamma/prompt.md)" "case-alpha-gamma"
expect_eq "sibling skill tag selects the near-miss case" \
  "$(selected s9 skills/gamma/SKILL.md)" "case-alpha-gamma"

git checkout -q -B s10 main
echo more >> README.md; git commit -qam "docs only"
out=$("$RUN" --mode changed 2>&1); rc=$?
expect_eq "no skill changed: exit 0" "$rc" "0"
expect_has "no skill changed: says nothing to run" "$out" "nothing to run"
expect_lacks "no skill changed: never calls claude" "$(cat "$STUB_LOG" 2>/dev/null)" "plugin eval"

git checkout -q -B s11 main
echo x >> skills/alpha/SKILL.md; echo x >> skills/beta/SKILL.md; git commit -qam "two skills"
out=$(MYSPEC_EVALS_DRY_RUN=1 "$RUN" --mode changed --case 'case-alpha*' --out "$TMP/out-s11" 2>&1)
expect_has "--case glob keeps matching selections" "$out" "  case-alpha-gamma"
expect_lacks "--case glob drops the rest" "$out" "  case-beta"

out=$("$RUN" --mode changed --base does-not-exist 2>&1); rc=$?
expect_eq "unknown --base: exit 2" "$rc" "2"
out=$("$RUN" --mode sometimes 2>&1); rc=$?
expect_eq "bad --mode: exit 2" "$rc" "2"

echo "# explicit base and full mode"
out=$(MYSPEC_EVALS_DRY_RUN=1 "$RUN" --mode changed --base "$BASE" --out "$TMP/out-b" 2>&1)
expect_has "--base is honoured" "$out" "base=${BASE:0:12}"
out=$(MYSPEC_EVALS_DRY_RUN=1 "$RUN" --mode full --out "$TMP/out-full" 2>&1)
expect_has "full: sonnet arm" "$out" "--model sonnet"
expect_has "full: haiku arm" "$out" "--model haiku"
expect_lacks "full: no --runs, so each case runs its own count" "$out" "--runs"
expect_has "full: header says per-case runs" "$out" "runs=per-case"
out3=$(MYSPEC_EVALS_DRY_RUN=1 "$RUN" --mode full --runs 3 --out "$TMP/out-full3" 2>&1)
expect_has "full --runs 3: passed through" "$out3" "--runs 3"
expect_has "full: judge pinned to sonnet" "$out" "--judge-model sonnet"
expect_has "full: per-model output dir" "$out" "$TMP/out-full/haiku"
for flag in --trust-plugin --scaffold --no-publish --max-cost-usd --allow-tools; do
  expect_has "full: passes $flag" "$out" "$flag"
done
expect_has "full: the grants come from evals/grants.txt (#723)" "$out" "--allow-tools Write Bash\\(git\\ probe-marker:\\*\\)"
expect_lacks "full: comment lines are not grants" "$out" "grant\\ comment"
mv evals/grants.txt "$TMP/grants.bak"
out=$(MYSPEC_EVALS_DRY_RUN=1 "$RUN" --mode full --out "$TMP/out-nogrants" 2>&1); rc=$?
expect_eq "no evals/grants.txt: exit 2" "$rc" "2"
expect_has "no evals/grants.txt: says so" "$out" "evals/grants.txt"
mv "$TMP/grants.bak" evals/grants.txt
fi  # part 1

if part 2; then
echo "# manual tier (#714) and on-change cases (#715)"
pe() { grep '^plugin-evals:' "$STUB_LOG" | tr '\n' '|'; }   # the cases each plugin eval call could see
out=$(MYSPEC_EVALS_DRY_RUN=1 "$RUN" --mode full --out "$TMP/out-man1" 2>&1)
expect_lacks "full: a manual case is not listed" "$out" "  case-manual"
expect_has "full: says it skipped the manual case" "$out" "skipped 1 manual case(s): case-manual"
expect_has "full without --changed-since: an on-change case runs" "$out" "  case-onchange"
expect_lacks "full: no tier filter on the single call" "$out" "--tag regression"
: > "$STUB_LOG"
"$RUN" --mode full --models sonnet --out "$TMP/out-man1b" >/dev/null 2>&1
expect_eq "full: the plugin copy plugin eval reads has no manual case" "$(pe)" \
  "plugin-evals: case-alpha case-alpha-gamma case-beta case-onchange grants.txt |"
expect_has "full: the copy keeps a skipped case's fixture, which another case may build on" \
  "$(grep '^plugin-fixtures:' "$STUB_LOG")" "case-manual/fixture.sh"
: > "$STUB_LOG"
"$RUN" --mode full --models sonnet --model-tags sonnet=skill:alpha --out "$TMP/out-man1c" >/dev/null 2>&1; rc=$?
expect_eq "full with --model-tags on a manual case's tag: runs, manual case still out" "$rc $(pe)" \
  "0 plugin-evals: case-alpha case-alpha-gamma case-beta case-onchange grants.txt |"
out=$(MYSPEC_EVALS_DRY_RUN=1 "$RUN" --mode full --models sonnet --case case-manual --out "$TMP/out-man2" 2>&1)
expect_has "full --case: a manual case runs when named" "$out" "--case case-manual"
out=$(MYSPEC_EVALS_DRY_RUN=1 "$RUN" --mode full --models haiku --model-tags haiku=near-miss --out "$TMP/out-man3" 2>&1)
expect_has "full with --model-tags: the model's own tags only" "$(printf '%s\n' "$out" | grep -- '--model haiku')" "--tag near-miss --allow-tools"

out=$(MYSPEC_EVALS_DRY_RUN=1 "$RUN" --mode full --changed-since HEAD --out "$TMP/out-oc1" 2>&1); rc=$?
expect_eq "--changed-since, nothing changed: exit 0" "$rc" 0
expect_lacks "--changed-since, nothing changed: the on-change case is not listed" "$out" "  case-onchange"
expect_has "--changed-since, nothing changed: says so" "$out" "skipped 1 capability or on-change case(s) unchanged since HEAD: case-onchange"
: > "$STUB_LOG"
rm -rf "$TMP/pd" && cp -R "$REPO" "$TMP/pd" && rm -rf "$TMP/pd/.git"   # not a git work tree
"$RUN" --mode full --models sonnet --changed-since HEAD --plugin-dir "$TMP/pd" --out "$TMP/out-oc1b" >/dev/null 2>&1
expect_eq "--changed-since with --plugin-dir: the copy leaves both skipped cases out" "$(pe)" \
  "plugin-evals: case-alpha case-alpha-gamma case-beta grants.txt |"
expect_eq "--plugin-dir is never changed" "$(cd "$TMP/pd/evals" && printf '%s ' *)" "_fixtures case-alpha case-alpha-gamma case-beta case-manual case-onchange grants.txt "
# A --plugin-dir that its enclosing repo gitignores still copies whole (#715 review).
rm -rf "$TMP/gi" && mkdir -p "$TMP/gi" && git -C "$TMP/gi" init -q && echo "dist/" > "$TMP/gi/.gitignore"
mkdir -p "$TMP/gi/dist" && cp -R "$TMP/pd" "$TMP/gi/dist/plugin"
: > "$STUB_LOG"
"$RUN" --mode full --models sonnet --plugin-dir "$TMP/gi/dist/plugin" --out "$TMP/out-oc1c" >/dev/null 2>&1
expect_eq "a gitignored --plugin-dir: the copy holds its cases" "$(pe)" \
  "plugin-evals: case-alpha case-alpha-gamma case-beta case-onchange grants.txt |"
out=$(MYSPEC_EVALS_DRY_RUN=1 "$RUN" --mode full --changed-since HEAD --case case-onchange --out "$TMP/out-oc2" 2>&1)
expect_has "--changed-since with --case: a named on-change case runs" "$out" "  case-onchange"
git checkout -q -B oc1 main
echo "delta v2" > skills/delta/SKILL.md; git commit -qam "delta changed"
out=$(MYSPEC_EVALS_DRY_RUN=1 "$RUN" --mode full --changed-since main --out "$TMP/out-oc3" 2>&1)
expect_has "--changed-since, its skill changed: the on-change case runs" "$out" "  case-onchange"
git checkout -q -B oc2 main
echo "prompt v2" >> evals/case-onchange/prompt.md; git commit -qam "case changed"
out=$(MYSPEC_EVALS_DRY_RUN=1 "$RUN" --mode full --changed-since main --out "$TMP/out-oc4" 2>&1)
expect_has "--changed-since, the case itself changed: it runs" "$out" "  case-onchange"
git checkout -q -B ag1 main
echo "uses the probe-agent" >> evals/case-beta/fixture.sh; git add -A; git commit -qm "names an agent"
mkdir -p agents && echo a > agents/probe-agent.md; git add -A; git commit -qm "agent changed"
out=$(MYSPEC_EVALS_DRY_RUN=1 "$RUN" --mode changed --base HEAD~1 --out "$TMP/out-ag1" 2>&1)
expect_has "a changed plugin agent selects the cases that name it" "$out" "  case-beta"
expect_lacks "and no other" "$out" "  case-alpha"
git checkout -q main
# #927: a plain capability case follows the same rule, and a regenerated
# project-instructions block alone is no change.
git checkout -q -B oc3 main
sed -i.bak 's/, on-change//' evals/case-onchange/prompt.md && rm evals/case-onchange/prompt.md.bak
printf '\n# BEGIN project-instructions: generated\nrules v1\n# END project-instructions\n' >> evals/case-onchange/case.yaml
git commit -qam "capability only, with a block"
sed -i.bak 's/rules v1/rules v2/' evals/case-onchange/case.yaml && rm evals/case-onchange/case.yaml.bak
git commit -qam "block regenerated"
out=$(MYSPEC_EVALS_DRY_RUN=1 "$RUN" --mode full --changed-since HEAD~1 --out "$TMP/out-oc6" 2>&1)
expect_has "--changed-since: a capability case with only a regenerated block is skipped" "$out" "unchanged since HEAD~1: case-onchange"
out=$(MYSPEC_EVALS_DRY_RUN=1 "$RUN" --mode changed --base HEAD~1 --out "$TMP/out-oc7" 2>&1)
expect_has "--mode changed still selects it" "$out" "  case-onchange"
echo "description: x" >> evals/case-onchange/case.yaml; git commit -qam "case.yaml changed outside the block"
out=$(MYSPEC_EVALS_DRY_RUN=1 "$RUN" --mode full --changed-since HEAD~1 --out "$TMP/out-oc8" 2>&1)
expect_has "--changed-since: a case.yaml change outside the block runs it" "$out" "  case-onchange"
# --changed-since: a _shared file selects only the report-only cases that name it.
since() { MYSPEC_EVALS_DRY_RUN=1 "$RUN" --mode full --changed-since HEAD~1 --out "$TMP/out-since" "$@" 2>&1; }
git checkout -q -B sh1 main
echo "delta, see _shared/unused.md" > skills/delta/SKILL.md
printf '\n# BEGIN project-instructions: generated\nsays unused\n# END project-instructions\n' >> evals/case-onchange/case.yaml
git commit -qam "delta reads unused.md"
echo v2 >> skills/_shared/unused.md; git commit -qam "unused.md changed"
out=$(since)
expect_has "--changed-since, _shared change: a case of a skill that reads it, naming it only in the generated block, is skipped" "$out" "unchanged since HEAD~1: case-onchange"
expect_has "--changed-since, _shared change: the regression cases still run" "$out" "  case-alpha"
expect_eq "--mode changed keeps the wider _shared rule" \
  "$(MYSPEC_EVALS_DRY_RUN=1 "$RUN" --mode changed --base HEAD~1 --out "$TMP/out-sh1" 2>&1 | grep -cx '  case-onchange')" 1
echo x >> skills/delta/SKILL.md; git add -A; git commit -q --amend -m "unused.md and delta changed"
expect_has "--changed-since, _shared and the skill itself changed: it runs" "$(since)" "  case-onchange"
for f in prompt.md case.yaml; do
  git checkout -q -B sh2 sh1~1
  echo "# follows unused.md" >> "evals/case-onchange/$f"; git commit -qam "the case names it"
  echo v2 >> skills/_shared/unused.md; git commit -qam "unused.md changed"
  expect_has "--changed-since, _shared change: a case naming it in $f runs" "$(since)" "  case-onchange"
done
# --same-workspace: an evals/_fixtures/ change that left the workspace alone.
git checkout -q -B sw1 main
printf '. ../_fixtures/lib.sh # with probe-agent\n' > evals/case-onchange/fixture.sh; git add -A; git commit -qm "sources lib.sh"
echo "# comment" >> evals/_fixtures/lib.sh; git commit -qam "lib.sh changed"
echo case-onchange > "$TMP/same"; echo case-onchange-2 > "$TMP/same-other"
expect_has "--changed-since, fixture change, no list: the case runs" "$(since)" "  case-onchange"
expect_has "--same-workspace: a listed case is skipped" "$(since --same-workspace "$TMP/same")" "unchanged since HEAD~1: case-onchange"
expect_has "--same-workspace: a case not listed runs" "$(since --same-workspace "$TMP/same-other")" "  case-onchange"
for f in skills/delta/SKILL.md evals/case-onchange/prompt.md agents/probe-agent.md; do
  git checkout -q -B sw2 sw1
  mkdir -p agents; echo "more" >> "$f"; git add -A; git commit -q --amend -m "lib.sh and $f changed"
  expect_has "--same-workspace: a listed case still runs when $f changed" "$(since --same-workspace "$TMP/same")" "  case-onchange"
done
"$RUN" --mode full --same-workspace "$TMP/same" >/dev/null 2>&1
expect_eq "--same-workspace without --changed-since: exit 2" "$?" 2
since --same-workspace "$TMP/no-such-file" >/dev/null
expect_eq "--same-workspace with a missing file: exit 2" "$?" 2
git checkout -q main
out=$("$RUN" --mode changed --changed-since HEAD 2>&1); rc=$?
expect_eq "--changed-since outside --mode full: exit 2" "$rc" 2
out=$("$RUN" --mode full --changed-since no-such-ref --out "$TMP/out-oc5" 2>&1); rc=$?
expect_eq "--changed-since with a bad ref: exit 2" "$rc" 2
fi  # part 2

if part 3; then
selected s1 skills/alpha/SKILL.md >/dev/null
selected s7 evals/_fixtures/lib.sh >/dev/null
git checkout -q main
echo "# --model-tags (#310)"
out=$(MYSPEC_EVALS_DRY_RUN=1 "$RUN" --mode full --model-tags haiku=near-miss,planted-flaw --out "$TMP/out-mt1" 2>&1)
expect_has "full: the tagged model gets one --tag per tag" "$(printf '%s\n' "$out" | grep -- '--model haiku')" "--tag near-miss --tag planted-flaw"
expect_lacks "full: other models are not filtered" "$(printf '%s\n' "$out" | grep -- '--model sonnet')" "--tag near-miss"
expect_has "full: says how many cases the filter keeps" "$out" "haiku: only cases tagged near-miss or planted-flaw (1 of 4)"
out=$(MYSPEC_EVALS_DRY_RUN=1 "$RUN" --mode full --model-tags haiku=planted-flaw --out "$TMP/out-mt2" 2>&1); rc=$?
expect_eq "full: a model no case is tagged for is skipped, exit 0" "$rc $(printf '%s\n' "$out" | grep -c -- '--model haiku')" "0 0"
expect_has "full: and says so" "$out" "haiku: no selected case is tagged planted-flaw; skipped"
out=$(MYSPEC_EVALS_DRY_RUN=1 "$RUN" --mode full --models haiku --model-tags haiku=planted-flaw --out "$TMP/out-mt3" 2>&1); rc=$?
expect_eq "full: nothing left to run at all: exit 0, no command" "$rc $(printf '%s\n' "$out" | grep -c '^dry-run')" "0 0"
out=$(MYSPEC_EVALS_DRY_RUN=1 "$RUN" --mode full --case 'case-beta' --model-tags haiku=near-miss --out "$TMP/out-mt4" 2>&1)
expect_eq "full: the filter applies after --case" "$(printf '%s\n' "$out" | grep -c -- '--model haiku')" 0
git checkout -q s7   # lib.sh change: selects all three cases
out=$(MYSPEC_EVALS_DRY_RUN=1 "$RUN" --mode changed --models sonnet,haiku --model-tags haiku=near-miss --out "$TMP/out-mt5" 2>&1)
expect_eq "changed: the tagged model runs only its cases, one invocation each" \
  "$(printf '%s\n' "$out" | grep -- '--model haiku' | grep -oE -- '--case [a-z-]+' | tr '\n' ' ')" "--case case-alpha-gamma "
expect_eq "changed: the other model runs every selected case" "$(printf '%s\n' "$out" | grep -c -- '--model sonnet')" 3
# case-manual carries skill:alpha; changed runs drop it before the tag filter (#714 review).
out=$(MYSPEC_EVALS_DRY_RUN=1 "$RUN" --mode changed --models sonnet --model-tags sonnet=skill:alpha --out "$TMP/out-mt6" 2>&1); rc=$?
expect_eq "changed: a manual case sharing a --model-tags tag is no error" "$rc" 0
expect_lacks "changed: that manual case is still skipped" "$out" "--case case-manual"
out=$("$RUN" --mode full --model-tags haiku 2>&1); rc=$?
expect_eq "--model-tags without =tags: exit 2" "$rc" 2

echo "# exit-code contract (stub claude)"
git checkout -q s1
: > "$STUB_LOG"
out=$("$RUN" --mode changed --out "$TMP/x0" 2>&1); rc=$?
expect_eq "passing run: exit 0" "$rc" "0"
expect_has "one invocation per selected case" "$(cat "$STUB_LOG")" "--case case-alpha-gamma"
expect_has "summary table printed" "$out" "CASE"
expect_has "summary shows fired indicator" "$out" "1/1"

out=$(STUB_SCORE=0.5 STUB_EXIT=1 "$RUN" --mode changed --out "$TMP/x1" 2>&1); rc=$?
expect_eq "below threshold, report-only: exit 0" "$rc" "0"
expect_has "below threshold is reported" "$out" "below threshold"
out=$(MYSPEC_EVALS_STRICT=1 STUB_SCORE=0.5 STUB_EXIT=1 "$RUN" --mode changed --out "$TMP/x2" 2>&1); rc=$?
expect_eq "below threshold, strict: exit 1" "$rc" "1"
out=$(MYSPEC_EVALS_STRICT=1 STUB_PARTIAL=true STUB_EXIT=2 "$RUN" --mode changed --out "$TMP/x3" 2>&1); rc=$?
expect_eq "cost ceiling / auth (eval exit 2): exit 2 even when strict" "$rc" "2"
out=$(STUB_WRITE=0 STUB_EXIT=1 STUB_STDERR="1 case file(s) failed to load" "$RUN" --mode changed --out "$TMP/x4" 2>&1); rc=$?
expect_eq "eval exit 1 with a load failure: exit 2" "$rc" "2"
out=$(STUB_WRITE=0 STUB_EXIT=1 "$RUN" --mode changed --out "$TMP/x4b" 2>&1); rc=$?
expect_eq "eval exit 1 without a result: exit 2" "$rc" "2"
out=$(STUB_EXIT=1 STUB_STDERR="1 case file(s) failed to load" "$RUN" --mode changed --out "$TMP/x4c" 2>&1); rc=$?
expect_eq "eval exit 1, result written but a case failed to load: exit 2" "$rc" "2"
out=$(MYSPEC_EVAL_CLAUDE="$TMP/no-such-claude" "$RUN" --mode changed --out "$TMP/x5" 2>&1); rc=$?
expect_eq "claude missing: exit 2" "$rc" "2"
out=$(STUB_LOGGED_IN=false "$RUN" --mode changed --out "$TMP/x6" 2>&1); rc=$?
expect_eq "not logged in: exit 2" "$rc" "2"
expect_has "not logged in: says how to fix" "$out" "claude auth login"

echo "# errored runs, reachability, deadline, cumulative cost, results dir"
out=$(STUB_ERROR='"exit 1: API Error: Connection refused"' STUB_SCORE=0.67 STUB_EXIT=1 "$RUN" --mode changed --out "$TMP/e1" 2>&1); rc=$?
expect_eq "run that ended in an API error: exit 2, not below threshold" "$rc" "2"
expect_lacks "API error: not reported as a low score" "$out" "0.67"
expect_has "API error: row marked as an error" "$out" "error"
out=$(MYSPEC_EVALS_STRICT=1 STUB_ERROR='"exit 1: API Error: Connection refused"' STUB_SCORE=0.67 STUB_EXIT=1 "$RUN" --mode changed --out "$TMP/e2" 2>&1); rc=$?
expect_eq "API error under strict: exit 2 (fail open), never 1" "$rc" "2"
out=$(STUB_ERROR='"exit 1: Reached maximum number of turns (6)"' "$RUN" --mode changed --out "$TMP/e3" 2>&1); rc=$?
expect_eq "max_turns cap is not an infrastructure error: exit 0" "$rc" "0"

: > "$STUB_LOG"
start=$(date +%s)
out=$(MYSPEC_EVAL_PROBE_URL="http://127.0.0.1:9/" "$RUN" --mode changed --out "$TMP/p1" 2>&1); rc=$?
expect_eq "API unreachable: exit 2" "$rc" "2"
expect_has "API unreachable: says so" "$out" "cannot reach"
expect_lacks "API unreachable: no eval run started" "$(cat "$STUB_LOG")" "plugin eval"
[ $(( $(date +%s) - start )) -lt 15 ] && ok "API unreachable: fails in seconds" || nok "API unreachable: fails in seconds"

git checkout -q s7   # lib.sh change: selects all three cases
: > "$STUB_LOG"
start=$(date +%s)
out=$(MYSPEC_EVAL_CONCURRENCY=1 MYSPEC_EVAL_DEADLINE_SECONDS=2 STUB_SLEEP=4 "$RUN" --mode changed --out "$TMP/d1" 2>&1); rc=$?
elapsed=$(( $(date +%s) - start ))
expect_eq "deadline: exit 2" "$rc" "2"
expect_has "deadline: says it stopped" "$out" "deadline of 2s reached"
expect_eq "deadline: no further case launched" "$(grep -c 'plugin eval' "$STUB_LOG")" "1"
[ "$elapsed" -lt 8 ] && ok "deadline: in-flight run stopped (${elapsed}s)" || nok "deadline: in-flight run stopped (${elapsed}s)"

: > "$STUB_LOG"
out=$(MYSPEC_EVAL_CONCURRENCY=1 MYSPEC_EVAL_MAX_COST_USD=0.015 STUB_COST=0.01 "$RUN" --mode changed --out "$TMP/c1" 2>&1); rc=$?
expect_eq "cumulative cost ceiling: exit 2" "$rc" "2"
expect_has "cumulative cost ceiling: says so" "$out" "cost ceiling \$0.015 reached"
expect_eq "cumulative cost ceiling: stops after the budget is spent" "$(grep -c 'plugin eval' "$STUB_LOG")" "2"
expect_has "cumulative cost ceiling: next invocation gets the remainder" "$(grep 'plugin eval' "$STUB_LOG" | sed -n 2p)" "--max-cost-usd 0.0050"
: > "$STUB_LOG"
LC_ALL=pl_PL.UTF-8 "$RUN" --mode changed --out "$TMP/c2" >/dev/null 2>&1
expect_has "cost passed with a dot even in a comma-decimal locale" "$(cat "$STUB_LOG")" "--max-cost-usd 2.0000"

rm -rf "$REPO/.eval-results"
MYSPEC_EVALS_DRY_RUN=1 "$RUN" --mode changed >/dev/null 2>&1 &
MYSPEC_EVALS_DRY_RUN=1 "$RUN" --mode changed >/dev/null 2>&1 &
wait
ndirs=$(ls -d "$REPO"/.eval-results/*-changed* 2>/dev/null | wc -l | tr -d ' ')
expect_eq "two runs started together get separate results dirs" "$ndirs" "2"
rm -rf "$REPO/.eval-results"
fi  # part 3

if part 4; then
selected s1 skills/alpha/SKILL.md >/dev/null
selected s2 skills/beta/SKILL.md >/dev/null
echo "# pre-push ref parsing"
HOOK="$REPO/.githooks/pre-push"
ZERO=0000000000000000000000000000000000000000
git checkout -q s1
tip=$(git rev-parse HEAD)
: > "$STUB_LOG"
out=$(echo "refs/heads/s1 $tip refs/heads/s1 $ZERO" | "$HOOK" origin "$ORIGIN" 2>&1); rc=$?
expect_eq "new branch: exit 0" "$rc" "0"
expect_has "new branch: range starts at merge base with origin/main" "$out" "base=${BASE:0:12}"
expect_has "new branch: runs the changed skill's cases" "$(cat "$STUB_LOG")" "--case case-alpha"
expect_has "new branch: 1 run" "$(cat "$STUB_LOG")" "--runs 1"
expect_has "new branch: sonnet" "$(cat "$STUB_LOG")" "--model sonnet"

git push -q origin s1
echo more >> README.md; git commit -qam "docs after push"
tip2=$(git rev-parse HEAD)
: > "$STUB_LOG"
out=$(echo "refs/heads/s1 $tip2 refs/heads/s1 $tip" | "$HOOK" origin "$ORIGIN" 2>&1); rc=$?
expect_eq "existing branch, docs-only push: exit 0" "$rc" "0"
expect_has "existing branch: range starts at the remote sha" "$out" "no eval cases cover"
expect_lacks "existing branch, docs-only: no eval run" "$(cat "$STUB_LOG")" "plugin eval"

: > "$STUB_LOG"
out=$(echo "(delete) $ZERO refs/heads/old $tip" | "$HOOK" origin "$ORIGIN" 2>&1); rc=$?
expect_eq "deleted ref: exit 0" "$rc" "0"
expect_eq "deleted ref: nothing runs" "$(cat "$STUB_LOG")" ""
expect_lacks "deleted ref: skipped as a deletion, silently" "$out" "not checked out"

out=$(echo "refs/tags/v9.9.9 $tip2 refs/tags/v9.9.9 $ZERO" | "$HOOK" origin "$ORIGIN" 2>&1); rc=$?
expect_eq "tag push: skipped" "$(cat "$STUB_LOG")" ""

out=$(echo "refs/heads/s2 $(git rev-parse s2) refs/heads/s2 $ZERO" | "$HOOK" origin "$ORIGIN" 2>&1); rc=$?
expect_eq "ref that is not HEAD: exit 0" "$rc" "0"
expect_has "ref that is not HEAD: explains the skip" "$out" "not checked out"

out=$(printf '' | "$HOOK" origin "$ORIGIN" 2>&1); rc=$?
expect_eq "empty stdin: exit 0" "$rc" "0"

git checkout -q -B s12 main
echo y >> skills/alpha/SKILL.md; git commit -qam "alpha again"
tip3=$(git rev-parse HEAD)
line="refs/heads/s12 $tip3 refs/heads/s12 $ZERO"
out=$(echo "$line" | MYSPEC_SKIP_EVALS=1 "$HOOK" origin "$ORIGIN" 2>&1); rc=$?
expect_eq "MYSPEC_SKIP_EVALS=1: exit 0" "$rc" "0"
expect_has "MYSPEC_SKIP_EVALS=1: says skipped" "$out" "skipped"
out=$(echo "$line" | MYSPEC_EVAL_CLAUDE="$TMP/no-such-claude" "$HOOK" origin "$ORIGIN" 2>&1); rc=$?
expect_eq "claude missing: hook fails open" "$rc" "0"
expect_has "claude missing: hook warns" "$out" "pushing anyway"
start=$(date +%s)
out=$(echo "$line" | STUB_LOGGED_IN=false "$HOOK" origin "$ORIGIN" 2>&1); rc=$?
expect_eq "not logged in: hook fails open" "$rc" "0"
[ $(( $(date +%s) - start )) -lt 20 ] && ok "not logged in: hook returns promptly" || nok "not logged in: hook returns promptly"
out=$(echo "$line" | STUB_SCORE=0.5 STUB_EXIT=1 "$HOOK" origin "$ORIGIN" 2>&1); rc=$?
expect_eq "below threshold, report-only: push allowed" "$rc" "0"
out=$(echo "$line" | MYSPEC_EVALS_STRICT=1 STUB_SCORE=0.5 STUB_EXIT=1 "$HOOK" origin "$ORIGIN" 2>&1); rc=$?
expect_eq "below threshold, strict: push blocked" "$rc" "1"

echo "# pre-push: hint first, agent skip, deadline, offline"
out=$(echo "$line" | "$HOOK" origin "$ORIGIN" 2>&1); rc=$?
first=$(printf '%s\n' "$out" | head -1)
expect_has "hint comes first: case count" "$first" "2 eval case(s)"
expect_has "hint comes first: time estimate" "$first" "about 60s"
expect_has "hint comes first: how to skip" "$first" "MYSPEC_SKIP_EVALS=1"
: > "$STUB_LOG"
out=$(echo "$line" | CLAUDECODE=1 "$HOOK" origin "$ORIGIN" 2>&1); rc=$?
expect_eq "inside Claude Code: exit 0" "$rc" "0"
expect_has "inside Claude Code: tells the agent to run the evals itself" "$out" "scripts/evals/run.sh --mode changed"
expect_lacks "inside Claude Code: no eval run" "$(cat "$STUB_LOG")" "plugin eval"
: > "$STUB_LOG"
out=$(echo "$line" | CLAUDECODE=1 MYSPEC_EVALS_IN_AGENT=1 "$HOOK" origin "$ORIGIN" 2>&1); rc=$?
expect_has "MYSPEC_EVALS_IN_AGENT=1: runs anyway" "$(cat "$STUB_LOG")" "plugin eval"
start=$(date +%s)
out=$(echo "$line" | MYSPEC_EVALS_STRICT=1 MYSPEC_EVAL_DEADLINE_SECONDS=2 STUB_SLEEP=6 "$HOOK" origin "$ORIGIN" 2>&1); rc=$?
expect_eq "deadline in the hook: push goes ahead even when strict" "$rc" "0"
[ $(( $(date +%s) - start )) -lt 10 ] && ok "deadline in the hook: returns promptly" || nok "deadline in the hook: returns promptly"
out=$(echo "$line" | MYSPEC_EVALS_STRICT=1 MYSPEC_EVAL_PROBE_URL="http://127.0.0.1:9/" "$HOOK" origin "$ORIGIN" 2>&1); rc=$?
expect_eq "offline push with strict: fails open" "$rc" "0"

echo "# pre-push: force push after a rebase"
git checkout -q -B fp main
echo "gamma work" >> skills/gamma/SKILL.md; git commit -qam "gamma change on the branch"
git push -q origin fp
old_tip=$(git rev-parse HEAD)
git checkout -q main
echo "beta work" >> skills/beta/SKILL.md; git commit -qam "beta change on main"
git push -q origin main
git checkout -q fp
git rebase -q main
new_tip=$(git rev-parse HEAD)
: > "$STUB_LOG"
out=$(echo "refs/heads/fp $new_tip refs/heads/fp $old_tip" | "$HOOK" origin "$ORIGIN" 2>&1); rc=$?
expect_has "force push after rebase: evaluates the branch's own change" "$(cat "$STUB_LOG")" "--case case-alpha-gamma"
expect_lacks "force push after rebase: does not evaluate main's change" "$(cat "$STUB_LOG")" "--case case-beta"

echo "# real git push through the hook (temp repo's own config only)"
git checkout -q s12
git config core.hooksPath .githooks
: > "$STUB_LOG"
out=$(git push -q origin s12 2>&1 < /dev/null); rc=$?
expect_eq "git push with the hook installed: succeeds" "$rc" "0"
expect_has "git push: the hook ran the changed skill's cases" "$(cat "$STUB_LOG")" "--case case-alpha"
: > "$STUB_LOG"
out=$(MYSPEC_EVALS_STRICT=1 STUB_SCORE=0.5 STUB_EXIT=1 git push -q origin s12:s12-strict 2>&1 < /dev/null); rc=$?
expect_eq "git push, strict and below threshold: push rejected" "$rc" "1"
if git ls-remote --exit-code origin refs/heads/s12-strict >/dev/null 2>&1; then nok "strict: branch must not reach the remote"; else ok "strict: branch did not reach the remote"; fi
git config --unset core.hooksPath

echo "# lint of the real evals/ suite"
cat > "$TMP/lint.cjs" <<'JS'
const fs = require('fs'), path = require('path');
const E = process.argv[2] || 'evals';
// Names only a Claude Code built-in has (check-graders.mjs BARE): a grader on
// one matches the bare call, and no file here changes it, so it needs no tag.
const BARE = new Set(['code-review']);
const problems = [];
for (const name of fs.readdirSync(E)) {
  const dir = path.join(E, name);
  if (!fs.statSync(dir).isDirectory() || !fs.existsSync(path.join(dir, 'prompt.md'))) continue;
  const prompt = fs.readFileSync(path.join(dir, 'prompt.md'), 'utf8');
  const tagLine = (prompt.match(/^tags:\s*\[(.*)\]\s*$/m) || [, ''])[1];
  const tags = tagLine.split(',').map((t) => t.trim()).filter(Boolean);
  const skillTags = new Set(tags.filter((t) => t.startsWith('skill:')).map((t) => t.slice(6)));
  const tiers = ['regression', 'capability', 'manual'].filter((t) => tags.includes(t));
  if (tiers.length === 0) problems.push(`${name}: no tier tag (regression|capability|manual)`);
  if (tiers.length > 1) problems.push(`${name}: two tier tags`);
  // The release suite runs a capability case once and a regression case the
  // default 3 times (evals/README.md, "Tiers"); the run count lives in the case.
  const runs = (prompt.match(/^runs:\s*(\S+)\s*$/m) || [])[1];
  if (tags.includes('capability') && runs !== '1') problems.push(`${name}: capability case without runs: 1`);
  if (tags.includes('regression') && runs !== undefined) problems.push(`${name}: regression case sets runs: ${runs} (the default 3 applies)`);
  if (skillTags.size === 0) problems.push(`${name}: no skill:<name> tag`);
  const gdir = path.join(dir, 'graders');
  const graders = fs.existsSync(gdir) ? fs.readdirSync(gdir).map((g) => fs.readFileSync(path.join(gdir, g), 'utf8')) : [];
  if (!graders.some((g) => /^type:\s*(regex|tool_used|tool_order|file_exists)\s*$/m.test(g))) problems.push(`${name}: no deterministic grader`);
  // A session that does nothing passes max: 0, not_contains and exists: false graders (#717).
  if (graders.length && graders.every((g) => /^max:\s*0\s*$/m.test(g) || /^match:\s*not_contains\s*$/m.test(g) || /^exists:\s*false\s*$/m.test(g))) problems.push(`${name}: no positive grader (every grader passes an empty session)`);
  for (const g of graders) {
    const m = g.match(/^input_match:.*"skill".*?\)?\??([a-z0-9-]+)"'\s*$/m);
    const bare = m && BARE.has(m[1]) && /"skill"\\s\*:\\s\*"[a-z0-9-]+"'\s*$/.test(m[0]);
    if (m && !bare && !skillTags.has(m[1])) problems.push(`${name}: grader names skill ${m[1]} but tags lack skill:${m[1]}`);
  }
  for (const s of skillTags) if (!fs.existsSync(path.join('skills', s, 'SKILL.md'))) problems.push(`${name}: skill:${s} is not a skill`);
  if (!/^\s*scaffold_script:/m.test(fs.readFileSync(path.join(dir, 'case.yaml'), 'utf8'))) problems.push(`${name}: case.yaml has no scaffold_script`);
}
console.log(problems.join('\n'));
JS
lint=$(cd "$SRC_ROOT" && node "$TMP/lint.cjs")
expect_eq "every case: one tier tag and its run count, skill tags matching its graders, a deterministic grader" "$lint" ""

# The tag exemption is the bare built-in shape alone: a sibling grader in the
# group form still needs its tag even though its pattern never says "myspec".
# Tags name a real skill so only the grader line can fail.
mkdir -p "$TMP/lint-evals/group-sibling/graders" "$TMP/lint-evals/bare-builtin/graders" "$TMP/lint-evals/absence-only/graders" "$TMP/lint-evals/no-file-only/graders"
for c in group-sibling bare-builtin absence-only no-file-only; do
  printf -- '---\ntags: [skill:feature-spec, regression]\n---\n\nprompt\n' > "$TMP/lint-evals/$c/prompt.md"
  printf 'context:\n  scaffold_script: fixture.sh\n' > "$TMP/lint-evals/$c/case.yaml"
  printf -- '---\ntype: regex\nmatch: not_contains\npattern: "failed"\n---\n' > "$TMP/lint-evals/$c/graders/no-failure.md"
done
# An exists: false file grader passes an empty session too (#717 review).
rm "$TMP/lint-evals/no-file-only/graders/no-failure.md"
printf -- '---\ntype: file_exists\npaths: [plan.md]\nexists: false\n---\n' > "$TMP/lint-evals/no-file-only/graders/no-plan.md"
# Each but absence-only also has a positive grader (#717).
for c in group-sibling bare-builtin; do
  printf -- '---\ntype: regex\npattern: "spec"\n---\n' > "$TMP/lint-evals/$c/graders/names-spec.md"
done
printf -- "---\ntype: tool_used\ntool: Skill\ninput_match: '\"skill\"\\\\s*:\\\\s*\"(?:[\\\\w-]+:)?feature-plan\"'\nmin: 0\nmax: 0\n---\n" > "$TMP/lint-evals/group-sibling/graders/not-feature-plan.md"
printf -- "---\ntype: tool_used\ntool: Skill\ninput_match: '\"skill\"\\\\s*:\\\\s*\"code-review\"'\nmin: 0\nmax: 0\n---\n" > "$TMP/lint-evals/bare-builtin/graders/not-code-review.md"
lint=$(cd "$SRC_ROOT" && node "$TMP/lint.cjs" "$TMP/lint-evals")
expect_eq "a case whose graders all pass an empty session fails the lint (#717)" "$(printf '%s\n' "$lint" | grep '^absence-only')" "absence-only: no positive grader (every grader passes an empty session)"
expect_eq "an exists: false file grader is not a positive grader" "$(printf '%s\n' "$lint" | grep '^no-file-only')" "no-file-only: no positive grader (every grader passes an empty session)"
expect_eq "a group-form sibling grader without its tag fails the lint; a bare built-in grader needs none" "$(printf '%s\n' "$lint" | grep -v '^absence-only\|^no-file-only')" "group-sibling: grader names skill feature-plan but tags lack skill:feature-plan"

# The tier sets the run count: capability cases run once, regression cases 3 times.
rm -rf "$TMP/lint-evals"
mkdir -p "$TMP/lint-evals/cap-no-runs/graders" "$TMP/lint-evals/reg-runs/graders" "$TMP/lint-evals/cap-ok/graders"
printf -- '---\ntags: [skill:feature-spec, capability]\n---\n\nprompt\n' > "$TMP/lint-evals/cap-no-runs/prompt.md"
printf -- '---\ntags: [skill:feature-spec, regression]\nruns: 1\n---\n\nprompt\n' > "$TMP/lint-evals/reg-runs/prompt.md"
printf -- '---\ntags: [skill:feature-spec, capability]\nruns: 1\n---\n\nprompt\n' > "$TMP/lint-evals/cap-ok/prompt.md"
for c in cap-no-runs reg-runs cap-ok; do
  printf 'context:\n  scaffold_script: fixture.sh\n' > "$TMP/lint-evals/$c/case.yaml"
  printf -- "---\ntype: file_exists\npath: x\n---\n" > "$TMP/lint-evals/$c/graders/g.md"
done
lint=$(cd "$SRC_ROOT" && node "$TMP/lint.cjs" "$TMP/lint-evals" | sort | tr '\n' '|')
expect_eq "a capability case needs runs: 1, a regression case keeps the default" "$lint" \
  "cap-no-runs: capability case without runs: 1|reg-runs: regression case sets runs: 1 (the default 3 applies)|"

# --changed-since selects a report-only case by the _shared files it names.
shared_cases() {  # shared_cases <file stem>: the capability cases whose description names it
  (cd "$SRC_ROOT/evals" && grep -lE "^description:.*_shared/$1\.md" -- */prompt.md | while IFS= read -r p; do
    grep -qE '^tags:.*capability' "$p" && echo "${p%/prompt.md}"; done)
}
expect_has "tech-spec-review-subagent names the reviewer prompt its passes-ai-dir grader tests" "$(shared_cases spec-reviewer-prompt)" "tech-spec-review-subagent"
for s in check-or-memory cross-spec-offer git-helpers review-output; do
  expect_eq "_shared/$s.md: a report-only case names it" "$([ -n "$(shared_cases "$s")" ] && echo yes)" yes
done
stale=$(cd "$SRC_ROOT" && grep -hoE '_shared/[A-Za-z0-9_-]+\.md' evals/*/prompt.md | sort -u | while IFS= read -r f; do [ -f "skills/$f" ] || echo "$f"; done)
expect_eq "every _shared file a case names exists" "$stale" ""
fi  # part 4


echo
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
