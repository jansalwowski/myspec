#!/usr/bin/env bash
# Tests for scripts/run-suites.sh: how it runs and reports suites, the CI
# output, and which passes it remembers. Stub suites in a repo of their own.
# Also which website/ changes test.yml runs on.
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
RUN="$ROOT/scripts/run-suites.sh"
TMP=$(cd "$(mktemp -d)" && pwd -P); trap 'rm -rf "$TMP"' EXIT
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null
unset GITHUB_EVENT_NAME GITHUB_BASE_REF
pass=0 fail=0
ok() { if [ "$2" = "$3" ]; then pass=$((pass + 1)); else fail=$((fail + 1)); printf 'FAIL %s\n  want: %s\n  got:  %s\n%s\n' "$1" "$3" "$2" "$(sed 's/^/    /' "$TMP/out")"; fi; }
run() { bash "$RUN" "$@" > "$TMP/out" 2>&1; echo $?; }
has() { grep -cE -- "$1" "$TMP/out"; }
ran() { cat "$TMP/ran" 2>/dev/null; rm -f "$TMP/ran"; }  # the suites that ran, in order

REPO="$TMP/repo"
git init -q -b main "$REPO" && cd "$REPO" || exit 1
git config user.email t@t; git config user.name t
mkdir -p t quality
echo "echo a >> '$TMP/ran'" > t/a.test.sh
echo "echo b >> '$TMP/ran'" > t/b.test.sh
echo "echo perf >> '$TMP/ran'" > t/a-perf.test.sh
printf 'echo "FAIL the broken thing"\nexit 1\n' > t/bad.test.sh
echo 'sleep 20' > t/slow.test.sh
printf '[ -e "%s/busy" ] && exit 0\ntouch "%s/busy"; exit 1\n' "$TMP" "$TMP" > t/busy.test.sh
commit() { git add -A && git commit -qm "$1"; }
commit init

# --- running and reporting ------------------------------------------------------
ok "all pass: exit 0" "$(run --jobs 1 t/a-perf.test.sh t/a.test.sh t/b.test.sh)" 0
ok "a -perf suite runs after the others" "$(ran | tr '\n' ' ')" "a b perf "
ok "the count" "$(has '3 of 3 suites passed \(0 reused')" 1
ok "the slowest suites are listed" "$(has '^  [0-9]+s t/(a|b|a-perf).test.sh$')" 3
ok "one fails: exit 1" "$(run t/a.test.sh t/bad.test.sh)" 1
ok "one fails: named with its failed check" "$(has '^FAIL t/bad.test.sh \(exit 1\)|^ +FAIL the broken thing')" 2
ok "over the limit: exit 1" "$(run --limit 1 t/slow.test.sh)" 1
ok "over the limit: says so" "$(has 'FAIL t/slow.test.sh .*timed out after 1 s')" 1
ok "a flaky suite without --retry: exit 1" "$(run t/busy.test.sh)" 1
rm -f "$TMP/busy"
ok "a flaky suite with --retry: exit 0" "$(run --retry t/busy.test.sh)" 0
ok "and the retry is named" "$(has '^RETRIED t/busy.test.sh')" 1
ok "no suite: exit 2" "$(run --jobs 2)" 2
ok "a bad number: exit 2" "$(run --limit x t/a.test.sh)" 2
ok "an unknown option: exit 2" "$(run --nope t/a.test.sh)" 2

# --- CI output --------------------------------------------------------------------
ok "--github: exit 1 on a failure" "$(run --github t/a.test.sh t/bad.test.sh)" 1
ok "--github: each log in a group with its seconds" "$(has '^::group::t/(a|bad).test.sh \([0-9]+s\)$|^::endgroup::$')" 4
ok "--github: pass and failure lines" "$(has '^PASS t/a.test.sh$|^::error file=t/bad.test.sh::t/bad.test.sh failed$')" 2
ok "--github: a timeout" "$(run --github --limit 1 t/slow.test.sh; has '^::error file=t/slow.test.sh::t/slow.test.sh timed out after 1 s$')" "1
1"
G=scripts/tests/eval-project-instructions.test.sh
mkdir -p scripts/tests evals
echo "echo gated >> '$TMP/ran'" > $G
commit gated
git update-ref refs/remotes/origin/main HEAD
echo x > other; commit other; ran > /dev/null
pr() { GITHUB_EVENT_NAME=pull_request GITHUB_BASE_REF=${BASE:-main} bash "$RUN" --github "$@" > "$TMP/out" 2>&1; echo $?; }
ok "a PR that changes nothing the gated suite reads: exit 0" "$(pr t/a.test.sh $G)" 0
ok "it is skipped" "$(ran | tr '\n' ' ')$(has "^::notice::skipped $G")" "a 1"
ok "alone, it is skipped too" "$(pr $G)" 0
BASE=gone pr $G > /dev/null; ok "the diff fails: it runs" "$(ran)" gated
run --github $G > /dev/null; ok "not a PR: it runs" "$(ran)" gated
# The helpers that the real suite sources.
helpers=$(sed -n 's/^# shellcheck source=//p' "$ROOT/$G")
ok "the gated suite sources helpers" "$([ -n "$helpers" ] && echo yes)" yes
for f in $helpers; do
  git update-ref refs/remotes/origin/main HEAD
  mkdir -p "${f%/*}"; echo x > "$f"; commit "$f"
  pr $G > /dev/null; ok "a PR that changes $f: it runs" "$(ran)" gated
done
git update-ref refs/remotes/origin/main HEAD
echo x > evals/x; commit evals
pr $G > /dev/null; ok "a PR that changes evals/: it runs" "$(ran)" gated

# --- stamps ----------------------------------------------------------------------
again() { run --stamps t "$@" t/a.test.sh > /dev/null; ran; }  # "a" when the suite ran
ok "stamps: the first run runs it" "$(again)" a
ok "stamps: the second does not" "$(again)" ""
ok "stamps: and says so" "$(has '1 of 1 suites passed \(1 reused')" 1
run t/a.test.sh > /dev/null
ok "without --stamps it runs" "$(ran)" a
ok "--fresh runs it" "$(again --fresh)" a
git worktree add -q --detach "$TMP/wt" HEAD
ok "a worktree on the same commit reuses it" "$(cd "$TMP/wt" && again)" ""
echo x > quality/x; commit quality
ok "a commit under quality/ reuses it" "$(again)" ""
echo y > other; commit other
ok "a commit elsewhere runs it" "$(again)" a

echo z > other
ok "a changed file: runs" "$(again)" a
ok "a changed file: says so" "$(has 'files differ from HEAD')" 1
git checkout -q other
echo z > new
ok "an untracked file: runs" "$(again)" a
commit new
ok "a dirty run left no stamp for the commit that followed" "$(again)" a

mkdir "$TMP/bin"
printf '#!/bin/sh\necho v0.0.1\n' > "$TMP/bin/node"; chmod +x "$TMP/bin/node"
ok "another node version: runs" "$(PATH="$TMP/bin:$PATH" again)" a
ok "the first node version: still reused" "$(again)" ""
ok "another caller's tag: runs" "$(run --stamps other t/a.test.sh > /dev/null; ran)" a
ok "--stamps without a tag: exit 2" "$(run --stamps t/a.test.sh)" 2

run --stamps t t/bad.test.sh > /dev/null
ok "a failed suite is not remembered: fails again" "$(run --stamps t t/bad.test.sh)" 1
rm -f "$TMP/busy"; run --stamps t --retry t/busy.test.sh > /dev/null
rm -f "$TMP/busy"
ok "a pass on the retry is remembered" "$(run --stamps t t/busy.test.sh)" 0
rm -f "$TMP/busy"
ok "with --fresh it fails" "$(run --stamps t --fresh t/busy.test.sh)" 1
rm -f "$TMP/busy"
ok "and that failure drops the stamp" "$(run --stamps t t/busy.test.sh)" 1

# A suite that changes the checkout stands in for a person who does.
echo "echo edit >> other; echo m >> '$TMP/ran'" > t/moves.test.sh
echo "git commit -q --allow-empty -m moved" > t/merges.test.sh
commit moves
ok "a file changed during the run: exit 3" "$(run --stamps t t/moves.test.sh)" 3
ok "a file changed during the run: says so" "$(has '^run-suites: the checkout changed during the run')" 1
git checkout -q other; ran > /dev/null
run --stamps t t/moves.test.sh > /dev/null
ok "a file changed during the run: not remembered" "$(ran)" m
git checkout -q other
ok "HEAD moved during the run: exit 3" "$(run --stamps t t/merges.test.sh)" 3
ok "HEAD moved and a suite failed: exit 3" "$(run --stamps t t/merges.test.sh t/bad.test.sh)" 3
ok "without --stamps the checkout may change: exit 0" "$(run t/merges.test.sh)" 0
git checkout -q other
run --stamps t "$REPO/t/b.test.sh" > /dev/null; ran > /dev/null
run --stamps t "$REPO/t/b.test.sh" > /dev/null
ok "a suite named by an absolute path is never remembered" "$(ran)" b

# --- --changed ---------------------------------------------------------------------
# A repo laid out like this one: one.sh reaches two.sh, and a suite names each.
CH="$TMP/ch"
git init -q -b main "$CH" && cd "$CH" || exit 1
git config user.email t@t; git config user.name t
mkdir -p lib/tests hooks/tests skills/s docs
echo '. "$D/two.sh"' > lib/one.sh
echo ': two' > lib/two.sh
echo ': # not run: "$D/one.sh"' > lib/three.sh
suite() { { printf '%s\n' "$2"; echo "echo '${1##*/}' \$TZ >> '$TMP/ran'"; } > "$1.test.sh"; }
suite lib/tests/uses-one ': "$D/one.sh"'
suite lib/tests/uses-two ': "$D/two.sh"'
suite lib/tests/uses-none '# a comment that names /two.sh'
suite lib/tests/by-stem 'for h in lib-four; do :; done'
suite lib/tests/reads-skill ': "$D/skills/s/SKILL.md"'
suite hooks/tests/no-jq-two ': "$D/two.sh"'
echo ':' > lib/lib-four.sh; echo x > skills/s/SKILL.md; echo x > docs/x.md
commit init; git update-ref refs/remotes/origin/main HEAD
names() { ran | sort | tr '\n' ' '; }
[ "$(uname -s)" = Darwin ] && nojq="" || nojq="no-jq-two UTC "
ok "--changed, nothing changed: exit 0" "$(run --changed)" 0
ok "and no suite ran" "$(names)$(has '0 changed files reach 0 suites')" 1
echo '# x' >> lib/two.sh
ok "--changed: exit 0" "$(TZ=Asia/Tokyo run --changed)" 0
ok "it runs the suites that reach the file, directly or not, in UTC" "$(names)" "${nojq}uses-one UTC uses-two UTC "
ok "on a Mac it names the no-jq suites it leaves out" "$(has 'left to CI on a Mac: hooks/tests/no-jq-two')" "$([ -n "$nojq" ] && echo 0 || echo 1)"
(cd docs && run --changed > /dev/null)
ok "from a subdirectory too" "$(names)" "${nojq}uses-one UTC uses-two UTC "
commit two; echo '# x' >> lib/lib-four.sh
ok "a committed and an uncommitted file" "$(run --changed > /dev/null; names)" "by-stem UTC ${nojq}uses-one UTC uses-two UTC "
git update-ref refs/remotes/origin/main HEAD; git checkout -q .
echo y > skills/s/SKILL.md; echo y > docs/x.md
ok "a file that is no script: the suites that name it" "$(run --changed > /dev/null; names)" "reads-skill UTC "
git checkout -q .; suite lib/tests/new ':'
ok "a new suite runs itself" "$(run --changed > /dev/null; names)" "new UTC "
rm lib/tests/new.test.sh; git rm -q lib/two.sh
ok "a deleted file still reaches the suites that name it" "$(run --changed > /dev/null; names)" "${nojq}uses-one UTC uses-two UTC "
git reset -q --hard
# only_file <path>: that file is the one change since origin/main, and the suites ran.
only_file() {
  git checkout -q . ; git clean -fdq; git update-ref refs/remotes/origin/main HEAD
  echo '# y' >> "$1"; run --changed > /dev/null; names
}
mkdir -p lib/srv lib/tests/srv framework-files website
echo ':' > lib/srv/start.sh; echo ':' > lib/tests/srv/a.test.js; echo ':' > lib/lonely.sh
echo x > framework-files/pre.md; echo x > website/x.md
suite lib/tests/uses-dir 'DIR="$D/srv"; for f in "$DIR"/*.js; do :; done'
suite lib/tests/starts-dir 'echo x >> framework-files/rules.md'
commit dirs
ok "a file in a directory that a suite names" "$(only_file lib/srv/start.sh)" "uses-dir UTC "
ok "a test file in such a directory" "$(only_file lib/tests/srv/a.test.js)" "uses-dir UTC "
ok "a directory named at the start of a path" "$(only_file framework-files/pre.md)" "starts-dir UTC "
libs="by-stem UTC reads-skill UTC starts-dir UTC uses-dir UTC uses-none UTC uses-one UTC uses-two UTC "
ok "a script that no suite names: every suite of its tree" "$(only_file lib/lonely.sh)" "$libs"
ok "and it is named" "$(has 'no suite names lib/lonely.sh: running the 7 suites of its tree')" 1
ok "a file in a tree that no suite names: every suite" "$(only_file website/x.md)" "$(printf '%s' "by-stem UTC ${nojq}$(printf '%s' "$libs" | sed 's/^by-stem UTC //')")"
ok "a file in docs/ that no suite names: none" "$(only_file docs/x.md)" ""
# This repository: what was missed once.
real() { (cd "$ROOT" && node scripts/affected-suites.mjs "$1" 2>&1); }
for f in "$ROOT"/lib/brainstorm-server/* "$ROOT"/lib/tests/brainstorm-server/*; do
  f=${f#"$ROOT"/}
  ok "$f reaches its suite" "$(real "$f" | grep -cx lib/tests/brainstorm-server.test.sh)$(real "$f" | grep -c 'no suite names')" 10
done
for f in framework-files/pre-flight.md framework-files/manifest.json; do
  ok "$f reaches self-install" "$(real "$f" | grep -cx scripts/tests/self-install.test.sh)" 1
done
ok "--changed with a suite: exit 2" "$(run --changed lib/tests/uses-two.test.sh)" 2
git update-ref -d refs/remotes/origin/main
ok "--changed without origin/main: exit 2" "$(run --changed)" 2
cd "$REPO" || exit 1

# --- test.yml ----------------------------------------------------------------------
# A PR that changes only website/ runs no tests, except for a file a suite
# reads: the `paths:` list names it after '!website/**'.
yml_paths=$(grep -E '^    paths: ' "$ROOT/.github/workflows/test.yml")
reads=$(grep -ohE '\}?/website/[A-Za-z0-9._/-]+' "$ROOT"/{lib,hooks,scripts}/tests/*.test.sh | sed 's|^}*/||' | sort -u)
ok "a suite reads a website/ file" "$([ -n "$reads" ] && echo yes)" yes
for f in $reads; do
  ok "a PR that changes only $f runs the tests" "$([[ "$yml_paths" == *"'!website/**'"*"'$f'"* ]] && echo yes)" yes
done

echo "run-suites: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
