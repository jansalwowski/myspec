#!/usr/bin/env bash
# parts.sh
# Sourced by the suites that take longest. Not a suite. Their checks run one
# after another and use about one core, so the parts of one suite side by
# side take a third to a half of its time. A full run gains little: it
# already starts programs as fast as a Mac can (fewer-starts.sh).
#
#   parts <names> "$@" -> put it right after `set -uo pipefail`. It runs the
#       suite once per name in <names> ("a b c"), all at once, prints each
#       part's output and the sum of their `N passed, M failed` lines, and
#       exits 1 when a part failed or printed no such line. In those runs it
#       returns, and the suite goes on.
#   part <name> -> true in that part: `if part a; then ... fi` around its
#       checks. Each part builds its own fixture, so what comes before the
#       first `part` is set-up only, with no check in it, and a part uses
#       nothing that another one made. A part starts in an empty folder, so
#       a `git -C "$X"` with no X fails there and does not reach this
#       repository; a suite finds its files from BASH_SOURCE.
#
# One part alone: MYSPEC_TEST_PART=<name> bash <suite>.
# bash 3.2 compatible (macOS /bin/bash).

parts() {
  local names="$1" dir p rc sum=0 bad=0 failed="" line self a args=()
  shift
  if [ -n "${MYSPEC_TEST_PART:-}" ]; then
    case " $names " in *" $MYSPEC_TEST_PART "*) ;; *) echo "FATAL: no part $MYSPEC_TEST_PART in: $names" >&2; exit 1 ;; esac
    TEST_PART=$MYSPEC_TEST_PART
    unset MYSPEC_TEST_PART
    return 0
  fi
  dir=$(mktemp -d) || exit 1
  self=$(cd "$(dirname "$0")" && pwd)/${0##*/}
  for a in "$@"; do
    [[ "$a" == /* ]] || [ ! -e "$a" ] || a=$PWD/$a
    args+=("$a")
  done
  mkdir "$dir/cwd" && cd "$dir/cwd" || exit 1
  for p in $names; do
    { MYSPEC_TEST_PART=$p bash "$self" ${args[@]+"${args[@]}"} > "$dir/$p" 2>&1; echo "$?" > "$dir/$p.rc"; } &
  done
  wait
  for p in $names; do
    cat "$dir/$p"
    rc=$(cat "$dir/$p.rc" 2>/dev/null)
    line=$(tail -1 "$dir/$p")
    if [[ "$line" =~ ([0-9]+)\ passed,\ ([0-9]+)\ failed ]]; then
      sum=$((sum + BASH_REMATCH[1])) bad=$((bad + BASH_REMATCH[2]))
    else
      failed="$failed $p"
    fi
    [ "$rc" = 0 ] || [[ " $failed " == *" $p "* ]] || failed="$failed $p"
  done
  cd / && rm -rf "$dir"
  [ -z "$failed" ] || echo "FAIL  part(s)$failed of ${0##*/}"
  echo "$sum passed, $bad failed"
  [ -z "$failed" ] && [ "$bad" -eq 0 ]
  exit
}

part() { [ "$TEST_PART" = "$1" ]; }
