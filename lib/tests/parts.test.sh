#!/usr/bin/env bash
# Tests for parts.sh: the sum of the parts' counts, a part that fails or dies
# before its count, one part alone, the folder a part starts in and the
# suite's arguments.
#
# Usage: parts.test.sh
# Exit 0 if all pass, 1 otherwise. bash 3.2 compatible (macOS /bin/bash).

# shellcheck disable=SC2016 # the suites written below expand these lines
set -uo pipefail

HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
ROOT=$(cd "$(mktemp -d)" && pwd -P)
trap 'rm -rf "$ROOT"' EXIT

PASS=0
FAIL=0
eq() {  # eq <got> <want> <name>
  if [ "$1" = "$2" ]; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); printf 'FAIL  %s\n  want: %s\n  got:  %s\n' "$3" "$2" "$1" >&2; fi
}

# suite <part a's lines> <part b's lines>: writes a suite of two parts.
suite() {
  cat > "$ROOT/s.sh" <<EOF
# shellcheck disable=SC2016 # the suites written below expand these lines
set -uo pipefail
. "$HERE/parts.sh"
parts "a b" "\$@"
P=0 F=0
if part a; then
$1
fi
if part b; then
$2
fi
printf '%d passed, %d failed\n' "\$P" "\$F"
[ "\$F" -eq 0 ]
EOF
}
run() { OUT=$(cd "$ROOT" && bash "${1:-$ROOT/s.sh}" "${@:2}" 2>&1); RC=$?; }

suite 'P=2; echo from-a' 'P=3; echo from-b'
run
eq "$RC|$OUT" "0|from-a
2 passed, 0 failed
from-b
3 passed, 0 failed
5 passed, 0 failed" "the parts' output in order, then the sum"

suite 'P=2' 'P=3; F=1'
run
eq "$RC|$(tail -2 <<< "$OUT")" "1|FAIL  part(s) b of s.sh
5 passed, 1 failed" "a failed check fails the suite"

suite 'P=2; exit 0' 'P=3'
run
eq "$RC|$(tail -2 <<< "$OUT")" "1|FAIL  part(s) a of s.sh
3 passed, 0 failed" "a part that ends before its count fails the suite, exit 0 or not"

suite 'P=2' 'P=3; echo "$NO_SUCH_NAME"'
run
eq "$RC|$(tail -2 <<< "$OUT")" "1|FAIL  part(s) b of s.sh
2 passed, 0 failed" "a part that dies of an unbound variable fails the suite"

suite 'P=2; echo from-a' 'P=3; echo from-b'
OUT=$(MYSPEC_TEST_PART=b bash "$ROOT/s.sh" 2>&1); RC=$?
eq "$RC|$OUT" "0|from-b
3 passed, 0 failed" "MYSPEC_TEST_PART runs one part alone"
OUT=$(MYSPEC_TEST_PART=c bash "$ROOT/s.sh" 2>&1); RC=$?
eq "$RC|$OUT" "1|FATAL: no part c in: a b" "an unknown part is an error"

# A suite started from a part must not take the part's name for its own.
suite 'echo "[${MYSPEC_TEST_PART-unset}]"' ':'
run
eq "$(head -1 <<< "$OUT")" "[unset]" "the checks do not see MYSPEC_TEST_PART"

git init -q "$ROOT/repo"
suite 'git -C "" rev-parse --show-toplevel 2>/dev/null || echo no-repo; ls -A' ':'
OUT=$(cd "$ROOT/repo" && bash "$ROOT/s.sh" 2>&1)
eq "$(head -2 <<< "$OUT")" "no-repo
0 passed, 0 failed" "a part starts in an empty folder outside the repository"

suite 'echo "$# $1 $2"' ':'
: > "$ROOT/file"
run s.sh file "a b"
eq "$RC|$(head -1 <<< "$OUT")" "0|2 $ROOT/file a b" "a relative suite path and file argument still work, and a space is kept"

printf '\n%d passed, %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
