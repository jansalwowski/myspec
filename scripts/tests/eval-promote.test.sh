#!/usr/bin/env bash
# Tests for scripts/evals/promote.mjs (#721): the capability cases that meet
# the promotion rule in evals/README.md ("Tiers"), and the regression cases
# whose latest stored runs did not all pass. No model calls: a fixture repo
# with tagged releases and baseline files in git.
#
# Usage: scripts/tests/eval-promote.test.sh

set -uo pipefail

SRC_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
PROMOTE="$SRC_ROOT/scripts/evals/promote.mjs"
TMP=$(cd "$(mktemp -d)" && pwd -P)
trap 'rm -rf "$TMP"' EXIT

pass=0 fail=0
ok() { pass=$((pass + 1)); echo "ok   $1"; }
nok() { fail=$((fail + 1)); echo "FAIL $1"; [ -n "${2:-}" ] && printf '%s\n' "$2" | sed 's/^/     /'; }
expect_eq() { if [ "$2" = "$3" ]; then ok "$1"; else nok "$1" "expected: [$3]
actual:   [$2]"; fi; }
expect_has() { case "$2" in *"$3"*) ok "$1" ;; *) nok "$1" "missing: [$3]
in: [$2]" ;; esac; }
expect_lacks() { case "$2" in *"$3"*) nok "$1" "unexpected: [$3]
in: [$2]" ;; *) ok "$1" ;; esac; }

REPO="$TMP/repo"
mkdir -p "$REPO/quality/baselines" && cd "$REPO" || exit 1
git init -q && git config user.email t@example.com && git config user.name t && git config commit.gpgsign false
mkcase() {  # mkcase <name> <tags>
  mkdir -p "evals/$1/graders"
  printf -- '---\ntags: [%s]\n---\n\nprompt\n' "$2" > "evals/$1/prompt.md"
  printf -- '---\ntype: regex\npattern: "done"\n---\n' > "evals/$1/graders/did-it.md"
}
# baseline <version> <case>=<passed,passed,...> ...
baseline() {
  local v="$1" first=1 c runs; shift
  {
    printf '{"version":"%s","tag":"v%s","models":{"sonnet":{"cases":{' "$v" "$v"
    for kv in "$@"; do
      c="${kv%%=*}" runs="${kv#*=}"
      [ "$first" = 1 ] || printf ','
      first=0
      printf '"%s":{"passed":[%s]}' "$c" "$runs"
    done
    printf '}}}}\n'
  } > "quality/baselines/v$v.json"
}
release() {  # release <version> <case>=<runs> ...: record the baseline, commit, tag
  baseline "$@"
  git add -A && git commit -qm "v$1" && git tag "v$1"
}

mkcase case-a "skill:x, capability"
mkcase case-b "skill:x, capability"
mkcase case-c "skill:x, regression"
mkcase case-m "skill:x, manual"
# case-p has only an absence grader until v1.3.0 (#717): its earlier passes
# say nothing about what the session did.
mkcase case-p "skill:x, capability"
rm "evals/case-p/graders/did-it.md"
printf -- '---\ntype: tool_used\ntool: Skill\nmin: 0\nmax: 0\n---\n' > "evals/case-p/graders/not-skill.md"
# case-y: an llm grader whose rubric body says "exists: false" is still
# positive; case-z: a tool_used grader with min: 0 and no max passes an empty
# session (#721 review).
mkcase case-y "skill:x, capability"
rm "evals/case-y/graders/did-it.md"
printf -- '---\ntype: llm\n---\n\nPass when the plan sets these two keys:\nexists: false\nmax: 0\n' > "evals/case-y/graders/judge.md"
mkcase case-z "skill:x, capability"
rm "evals/case-z/graders/did-it.md"
printf -- '---\ntype: tool_used\ntool: Skill\nmin: 0\n---\n' > "evals/case-z/graders/any-skill.md"
# case-r: a regression case whose latest failure a re-run wrote over.
mkcase case-r "skill:x, regression"
release 1.0.0 case-a=true case-b=true case-c=true,true,true case-m=true case-p=true case-y=true case-z=true case-r=true,true,true
release 1.1.0 case-a=true case-b=true case-c=true,true,true case-m=true case-p=true case-y=true case-z=true case-r=true,true,true
release 1.2.0 case-a=true case-b=false case-c=true,true,true case-m=true case-p=true case-y=true case-z=true case-r=true,true,true
# case-late is added now; the older files get re-runs of it on their tags,
# which say nothing about how stable the case is.
mkcase case-late "skill:x, capability"
printf -- '---\ntype: regex\npattern: "done"\n---\n' > "evals/case-p/graders/did-it.md"
release 1.3.0 case-a=true case-b=true case-c=true,true,true case-late=true case-m=true case-p=true case-y=true case-z=true case-r=true,true,true
# A later release check re-ran v1.2.0 and wrote a pass over case-b's failure,
# and added case-late to the older files.
baseline 1.2.0 case-a=true case-b=true case-c=true,true,true case-late=true case-m=true case-p=true case-y=true case-z=true case-r=true,true,true
baseline 1.1.0 case-a=true case-b=true case-c=true,true,true case-late=true case-m=true case-p=true case-y=true case-z=true case-r=true,true,true
git add -A && git commit -qm "re-run v1.1.0 and v1.2.0"
release 1.4.0 case-a=true case-b=true case-c=true,true,true case-late=true case-m=true case-p=true case-y=true case-z=true case-r=true,true,true
release 1.5.0 case-a=true case-b=true case-c=true,false,true case-late=true case-m=true case-p=true case-y=true case-z=true case-r=true,false,true
baseline 1.5.0 case-a=true case-b=true case-c=true,false,true case-late=true case-m=true case-p=true case-y=true case-z=true case-r=true,true,true
git add -A && git commit -qm "re-run v1.5.0"

out=$(node "$PROMOTE" 2>&1); rc=$?
expect_eq "exit 0" "$rc" 0
expect_has "a capability case passing 6 releases in a row is a candidate" "$out" "PROMOTE case-a: 6 releases in a row (v1.0.0 to v1.5.0, 6 runs)"
expect_lacks "a failure written over by a later re-run still breaks the streak" "$out" "PROMOTE case-b"
expect_has "and its streak counts from after that failure" "$out" "capability case-b: 3 releases in a row"
expect_lacks "a release whose tag lacks the case does not count" "$out" "PROMOTE case-late"
expect_has "the late case's streak starts at the tag that has it" "$out" "capability case-late: 3 releases in a row"
expect_lacks "releases before a case had a positive grader do not count" "$out" "PROMOTE case-p"
expect_has "its streak starts at the tag with the positive grader" "$out" "capability case-p: 3 releases in a row (v1.3.0 to v1.5.0"
expect_has "a regression case below 1.0 in the latest baseline is listed" "$out" "BELOW case-c: v1.5.0 passed 2 of 3 runs"
expect_lacks "a manual case is not a candidate" "$out" "case-m"
expect_lacks "a regression case is not a promotion candidate" "$out" "PROMOTE case-c"
expect_has "a rubric body line does not make an llm grader an absence grader" "$out" "PROMOTE case-y"
expect_lacks "a min: 0 grader with no max is an absence grader" "$out" "case-z"
expect_has "a regression failure written over by a re-run is still listed" "$out" "BELOW case-r: v1.5.0 had a failed run, written over by a re-run"

out=$(node "$PROMOTE" --min 3 2>&1)
expect_has "--min lowers the streak needed" "$out" "PROMOTE case-b: 3 releases in a row (v1.3.0 to v1.5.0, 3 runs)"

out=$(node "$PROMOTE" --json 2>&1)
expect_eq "--json: the candidates and the cases below 1.0" \
  "$(printf '%s' "$out" | node -e 'const d = JSON.parse(require("fs").readFileSync(0, "utf8")); console.log(JSON.stringify([d.model, d.promote.map((c) => c.case), d.below.map((c) => c.case)]))')" \
  '["sonnet",["case-a","case-y"],["case-c","case-r"]]'

out=$(node "$PROMOTE" --model haiku 2>&1); rc=$?
expect_eq "a model no baseline has: exit 0, nothing to promote" "$rc $(printf '%s\n' "$out" | grep -c '^PROMOTE')" "0 0"

# The release being cut: /release commits its baseline before the tag.
release 1.6.0 case-a=true case-b=true case-c=true,true,true case-late=true case-m=true case-p=true case-y=true case-z=true case-r=true,true,true
baseline 1.7.0 case-a=false case-b=true case-c=true,true,true case-late=true case-m=true case-p=true case-y=true case-z=true case-r=true,true,true
git add -A && git commit -qm "baseline v1.7.0, not tagged yet"
out=$(node "$PROMOTE" 2>&1); rc=$?
expect_eq "the newest release without its tag yet: checked against HEAD, exit 0" "$rc" 0
expect_lacks "its failure breaks the streak" "$out" "PROMOTE case-a"

# A clone without tags or history cannot apply the rule.
git clone -q --no-tags "file://$REPO" "$TMP/notags"
out=$(cd "$TMP/notags" && node "$PROMOTE" 2>&1); rc=$?
expect_eq "a clone without tags: exit 2" "$rc" 2
expect_has "and says to fetch them" "$out" "git fetch --tags"
git clone -q --depth 1 "file://$REPO" "$TMP/shallow"
out=$(cd "$TMP/shallow" && node "$PROMOTE" 2>&1); rc=$?
expect_eq "a shallow clone: exit 2" "$rc" 2

out=$(cd "$TMP" && node "$PROMOTE" 2>&1); rc=$?
expect_eq "outside a git work tree: exit 2" "$rc" 2

# The real repo: runs, and every candidate it names is a capability case.
out=$(cd "$SRC_ROOT" && node "$PROMOTE" 2>&1); rc=$?
expect_eq "the real repo: exit 0" "$rc" 0
bad=$(printf '%s\n' "$out" | sed -n 's/^PROMOTE \([^:]*\):.*/\1/p' | while IFS= read -r c; do grep -q '^tags:.*\bcapability\b' "$SRC_ROOT/evals/$c/prompt.md" || echo "$c"; done)
expect_eq "the real repo: every candidate is a capability case" "$bad" ""

echo
echo "eval-promote: $pass passed, $fail failed"
[ "$fail" = 0 ]
