#!/usr/bin/env bash
# Tests for lib/tests/fewer-starts.sh, which the slow suites trust in place of
# grep, `jq -Rs` and a new bash: each form gives what the program gives.
#
# Usage: fewer-starts.test.sh
set -uo pipefail

# shellcheck source=lib/tests/fewer-starts.sh
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/fewer-starts.sh"
TMP=$(cd "$(mktemp -d)" && pwd -P)
trap 'rm -rf "$TMP"' EXIT
pass=0 fail=0
is() {  # is <desc> <got> <want>
  if [ "$2" = "$3" ]; then pass=$((pass + 1)); else fail=$((fail + 1)); printf 'FAIL  %s\n  want: %s\n  got:  %s\n' "$1" "$3" "$2" >&2; fi
}

# --- tgrep: the output and status of grep, from a file and from stdin -----------
# The pairs cover each option form, and both the patterns tgrep reads itself
# and those it hands to grep.
printf 'a b\nfoo.bar\n\n  x\\y [z]\ndeny "q"\n' > "$TMP/lines"
printf 'no newline' > "$TMP/open"
: > "$TMP/empty"
printf '\n\n' > "$TMP/blank"
same() {  # same <file> <grep args>
  local f="$1" want got
  shift
  want=$(command grep "$@" "$TMP/$f" 2>/dev/null; echo " $?")
  got=$(tgrep "$@" "$TMP/$f" 2>/dev/null; echo " $?")
  is "tgrep $* $f" "$got" "$want"
  got=$(tgrep "$@" < "$TMP/$f" 2>/dev/null; echo " $?")
  is "tgrep $* < $f" "$got" "$want"
}
for f in lines open empty blank; do
  for o in -q -c; do
    for p in 'a b' '^a' '^b' 'foo.bar' 'o*b'; do same "$f" "$o" -- "$p"; done
  done
  for o in -qF -cF; do
    for p in 'foo.bar' 'foo-bar' 'x\y [z]' 'no new'; do same "$f" "$o" "$p"; done
  done
  for o in -qxF -cxF; do
    for p in 'a b' 'a' 'no newline'; do same "$f" "$o" -- "$p"; done
  done
  for o in -qE -cE; do
    for p in '^(a|x)' 'o+\.b' '^$' '\bbar' '('; do same "$f" "$o" "$p"; done
  done
done
same lines -n 'a b'
same lines -qi 'DENY'
tgrep -q 'a b' "$TMP/gone" 2>/dev/null
is "tgrep on a missing file: exit 2, as grep" "$?" 2

# --- json_enc: what jq prints --------------------------------------------------
# shellcheck disable=SC2016 # literal text
for s in '' 'plain' 'a "b" \c' $'two\nlines\ttab\r' 'zażółć $x `y`'; do
  json_enc got "$s"
  is "json_enc of: $s" "$got" "$(printf '%s' "$s" | jq -Rs .)"
done
(json_enc got $'\001') 2>/dev/null
is "json_enc of a control character it cannot write: exit 1" "$?" 1

# --- in_fork: what a new bash gives --------------------------------------------
# shellcheck disable=SC2016 # the script's own variables
printf '%s\n' 'echo "args $# $1|${mine-unset}|${SENT-unset}|${PRE-unset}|$-" | sed "s/[^aeu|]*$//"' \
  'declare -F is >/dev/null && echo "sees a function of the suite"' \
  'IFS= read -r line; echo "stdin $line"' \
  'trap "echo bye" EXIT' 'set -e' 'mine=changed' 'false' 'echo "not reached"' > "$TMP/s.sh"
mine=1
export SENT=2
want=$(echo in | PRE=3 bash "$TMP/s.sh" 'x y'; echo "rc $?")
got=$(echo in | PRE=3 in_fork "$TMP/s.sh" 'x y'; echo "rc $?")
is "in_fork: arguments, variables, stdin, EXIT trap, set -e and status" "$got" "$want"
is "in_fork: the script ran to its failing command" "$(grep -cE '^(args 1 x y\|unset\|2\|3\||stdin in|bye|rc 1)' <<< "$got")" 4
is "in_fork: the suite's own variable is untouched" "$mine" 1

echo "fewer-starts: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
