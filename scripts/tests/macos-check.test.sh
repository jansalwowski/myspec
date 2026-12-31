#!/usr/bin/env bash
# Tests for scripts/macos-check.sh: the macOS guard, its default list, and the
# options it hands to scripts/run-suites.sh (run-suites.test.sh tests those).
# The scripts run from a repo of their own, with stub suites.
set -uo pipefail
SCRIPTS="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null
pass=0 fail=0
ok() { if [ "$2" = "$3" ]; then pass=$((pass + 1)); else fail=$((fail + 1)); printf 'FAIL %s\n  want: %s\n  got:  %s\n' "$1" "$3" "$2"; fi; }
stub() { mkdir -p "$TMP/$1"; printf '#!/bin/sh\necho %s\n' "$1" > "$TMP/$1/uname"; chmod +x "$TMP/$1/uname"; }
stub Linux; stub Darwin
printf '#!/bin/sh\necho 0.0\n' > "$TMP/Darwin/sw_vers"; chmod +x "$TMP/Darwin/sw_vers"

REPO="$TMP/repo"
mkdir -p "$REPO/scripts" "$REPO/lib/tests" "$REPO/hooks/tests"
cp "$SCRIPTS/macos-check.sh" "$SCRIPTS/run-suites.sh" "$REPO/scripts/"
echo 'exit 0' > "$REPO/lib/tests/good.test.sh"
echo 'exit 0' > "$REPO/hooks/tests/quick-perf.test.sh"
echo 'exit 0' > "$REPO/hooks/tests/no-jq-x.test.sh"
printf 'echo "FAIL the broken thing"\nexit 1\n' > "$TMP/bad.test.sh"
printf '[ -e "%s/ran" ] && exit 0\ntouch "%s/ran"; exit 1\n' "$TMP" "$TMP" > "$TMP/busy.test.sh"
git init -q "$REPO" && git -C "$REPO" add -A && git -C "$REPO" -c user.email=t@t -c user.name=t commit -qm init
check() { PATH="$TMP/$1:$PATH" "$REPO/scripts/macos-check.sh" "${@:2}" > "$TMP/out" 2>&1; echo $?; }
has() { grep -cE -- "$1" "$TMP/out"; }

ok "off macOS it checks nothing and says so with exit 2" "$(check Linux)" 2
ok "all pass: exit 0" "$(check Darwin)" 0
ok "the default list is lib/ and hooks/ without no-jq*" "$(has '2 of 2 suites passed \(0 reused')" 1
ok "it names the macOS version" "$(has 'on macOS [0-9.]+, bash [0-9]')" 1
ok "a second run: exit 0" "$(check Darwin)" 0
ok "a second run reuses both" "$(has '2 of 2 suites passed \(2 reused')" 1
ok "--fresh: exit 0" "$(check Darwin --fresh)" 0
ok "--fresh reuses none" "$(has '2 of 2 suites passed \(0 reused')" 1
# A direct run can have another awk first on PATH, so its passes do not count.
echo 'exit 0' > "$REPO/lib/tests/direct.test.sh"
git -C "$REPO" add -A && git -C "$REPO" -c user.email=t@t -c user.name=t commit -qm direct
mkdir "$TMP/gnu"; ln -s "$(command -v awk)" "$TMP/gnu/awk"
(cd "$REPO" && PATH="$TMP/gnu:/usr/bin:/bin:/usr/sbin:/sbin:$TMP/Darwin:$PATH" bash scripts/run-suites.sh --stamps other lib/tests/direct.test.sh) > /dev/null 2>&1
check Darwin lib/tests/direct.test.sh > /dev/null
ok "a pass of a direct run-suites.sh run is not reused" "$(has '1 of 1 suites passed \(0 reused')" 1
ok "a no-jq suite named as an argument: exit 0" "$(check Darwin hooks/tests/no-jq-x.test.sh)" 0
ok "a no-jq suite named as an argument runs" "$(has '1 of 1 suites passed \(0 reused')" 1
ok "one fails: exit 1" "$(check Darwin lib/tests/good.test.sh "$TMP/bad.test.sh")" 1
ok "one fails: names the suite and its failure" "$(has 'FAIL .*bad.test.sh \(exit 1\)|FAIL the broken thing')" 2
ok "a suite that passes on its second run: exit 0" "$(check Darwin "$TMP/busy.test.sh")" 0
ok "and the retry is named" "$(has '^RETRIED .*busy.test.sh')" 1

echo "macos-check: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
