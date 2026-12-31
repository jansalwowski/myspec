#!/usr/bin/env bash
# Tests for scripts/run-suites.sh: how it runs and reports suites, the CI
# output, and which passes it remembers. Stub suites in a repo of their own.
set -uo pipefail
RUN="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/run-suites.sh"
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
echo x > evals/x; commit evals
pr $G > /dev/null; ok "a PR that changes evals/: it runs" "$(ran)" gated

# --- stamps ----------------------------------------------------------------------
again() { run --stamps "$@" t/a.test.sh > /dev/null; ran; }  # "a" when the suite ran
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

run --stamps t/bad.test.sh > /dev/null
ok "a failed suite is not remembered: fails again" "$(run --stamps t/bad.test.sh)" 1
rm -f "$TMP/busy"; run --stamps --retry t/busy.test.sh > /dev/null
rm -f "$TMP/busy"
ok "a pass on the retry is remembered" "$(run --stamps t/busy.test.sh)" 0
rm -f "$TMP/busy"
ok "with --fresh it fails" "$(run --stamps --fresh t/busy.test.sh)" 1
rm -f "$TMP/busy"
ok "and that failure drops the stamp" "$(run --stamps t/busy.test.sh)" 1

echo "echo edit >> other; echo m >> '$TMP/ran'" > t/moves.test.sh; commit moves
run --stamps t/moves.test.sh > /dev/null; git checkout -q other; ran > /dev/null
run --stamps t/moves.test.sh > /dev/null
ok "a file changed during the run: not remembered" "$(ran)" m
git checkout -q other
run --stamps "$REPO/t/b.test.sh" > /dev/null; ran > /dev/null
run --stamps "$REPO/t/b.test.sh" > /dev/null
ok "a suite named by an absolute path is never remembered" "$(ran)" b

echo "run-suites: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
