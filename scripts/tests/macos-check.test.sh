#!/usr/bin/env bash
# Tests for scripts/macos-check.sh.
set -uo pipefail
CHECK="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/macos-check.sh"
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
pass=0 fail=0
ok() { if [ "$2" = "$3" ]; then pass=$((pass + 1)); else fail=$((fail + 1)); printf 'FAIL %s\n  want: %s\n  got:  %s\n' "$1" "$3" "$2"; fi; }
stub() { mkdir -p "$TMP/$1"; printf '#!/bin/sh\necho %s\n' "$1" > "$TMP/$1/uname"; chmod +x "$TMP/$1/uname"; }
stub Linux; stub Darwin
printf '#!/bin/sh\necho 0.0\n' > "$TMP/Darwin/sw_vers"; chmod +x "$TMP/Darwin/sw_vers"
echo 'exit 0' > "$TMP/good.test.sh"
printf 'echo "FAIL the broken thing"\nexit 1\n' > "$TMP/bad.test.sh"
echo 'exit 0' > "$TMP/quick-perf.test.sh"

PATH="$TMP/Linux:$PATH" "$CHECK" "$TMP/good.test.sh" > "$TMP/out" 2>&1
ok "off macOS it checks nothing and says so with exit 2" "$?" 2
PATH="$TMP/Darwin:$PATH" "$CHECK" "$TMP/good.test.sh" "$TMP/quick-perf.test.sh" > "$TMP/out" 2>&1
ok "all pass: exit 0" "$?" 0
ok "all pass: the count covers perf suites" "$(grep -c '2 of 2 suites passed' "$TMP/out")" 1
PATH="$TMP/Darwin:$PATH" "$CHECK" "$TMP/good.test.sh" "$TMP/bad.test.sh" > "$TMP/out" 2>&1
ok "one fails: exit 1" "$?" 1
ok "one fails: names the suite and its failure" "$(grep -cE 'FAIL .*bad.test.sh \(exit 1\)|FAIL the broken thing' "$TMP/out")" 2
printf '[ -e "%s/ran" ] && exit 0\ntouch "%s/ran"; exit 1\n' "$TMP" "$TMP" > "$TMP/busy.test.sh"
PATH="$TMP/Darwin:$PATH" "$CHECK" "$TMP/busy.test.sh" > "$TMP/out" 2>&1
ok "a suite that passes on its second run: exit 0" "$?" 0
ok "and the retry is named" "$(grep -c '^RETRIED .*busy.test.sh' "$TMP/out")" 1

echo "macos-check: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
