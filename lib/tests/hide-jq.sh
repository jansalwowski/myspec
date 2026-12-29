#!/usr/bin/env bash
# hide-jq.sh
# Sourced by the suites that run a hook without jq (#830). Not a suite.
#
#   REAL_JQ -> the jq binary, set when this file is sourced; a jq shim
#       execs it, since `command -v jq` names the function below.
#   path_without_jq <dir> [PATH [tool...]] -> prints PATH (default $PATH)
#       with each directory that holds a jq (or a named tool) replaced by a
#       copy under <dir>: symlinks to every entry but those. Every other tool
#       stays reachable.
#   with_jq <command> -> the command, run with jq on PATH (below).
#   suites_without_jq ... -> runs suites with jq hidden from their hooks
#       (below; no-jq*.test.sh).
#   hide_jq_from_hooks -> when MYSPEC_TEST_NO_JQ_PATH is set (no-jq.test.sh
#       sets it), sets PATH to it and makes jq a shell function that runs
#       REAL_JQ. The suite's own jq calls (payloads, checks) keep working,
#       and a hook the suite starts as a new process finds no jq.
#
# bash 3.2 compatible (macOS /bin/bash).

REAL_JQ=$(type -P jq) || REAL_JQ=""

path_without_jq() {
  local base="$1" path="${2-$PATH}" out="" d n=0 copy t hit IFS=:
  shift 2 2>/dev/null || shift
  mkdir -p "$base" || return 1
  for d in $path; do
    [ -n "$d" ] || continue
    hit=""
    for t in jq "$@"; do [ ! -e "$d/$t" ] || hit=1; done
    if [ -n "$hit" ]; then
      n=$((n + 1))
      copy="$base/$n"
      mkdir -p "$copy"
      ln -s "$d"/* "$copy"/ 2>/dev/null
      for t in jq "$@"; do rm -f "$copy/$t"; done
      d="$copy"
    fi
    out="${out:+$out:}$d"
  done
  printf '%s\n' "$out"
}

hide_jq_from_hooks() {
  [ -n "${MYSPEC_TEST_NO_JQ_PATH:-}" ] || return 0
  [ -n "$REAL_JQ" ] || { echo "FATAL: hide-jq: no jq to keep for the suite" >&2; exit 1; }
  # shellcheck disable=SC2317,SC2329 # called by the sourcing suite
  jq() { "$REAL_JQ" "$@"; }
  PATH="$MYSPEC_TEST_NO_JQ_PATH"
  export PATH
  if type -P jq >/dev/null 2>&1; then
    echo "FATAL: hide-jq: jq still on MYSPEC_TEST_NO_JQ_PATH" >&2
    exit 1
  fi
}

# with_jq <command> [arg...] -> runs the command with jq on PATH: a script a
# skill runs (verify-suite.sh, worktree-provision.sh) that a suite uses to
# set up a hook's input, and that still needs jq.
with_jq() {
  PATH="${REAL_JQ%/*}:$PATH" "$@"
}

# suites_without_jq <plugin> <log dir> <no-jq PATH> <timed> <suite>... ->
# runs each suite (a path under <plugin> without .test.sh) with jq hidden
# from its hooks, and calls the sourcing suite's ok, or fail with the failed
# lines. <timed> is a space-separated list run first, one at a time, so the
# load of the others does not push a hook over a time budget; the rest run
# side by side.
suites_without_jq() {
  local plugin=$1 logs=$2 nojq=$3 timed=$4 s rc
  shift 4
  for s in $timed; do _suite_without_jq "$s"; done
  for s in "$@"; do _suite_without_jq "$s" & done
  wait
  for s in $timed "$@"; do
    rc=$(cat "$logs/${s##*/}.rc" 2>/dev/null || echo none)
    if [ "$rc" = 0 ]; then
      ok
    else
      fail "$s without jq (exit $rc):
$(grep -E '^FAIL|passed' "$logs/${s##*/}.log" | head -20)"
    fi
  done
}
_suite_without_jq() {
  MYSPEC_TEST_NO_JQ_PATH="$nojq" TZ=UTC bash "$plugin/$1.test.sh" > "$logs/${1##*/}.log" 2>&1
  printf '%s\n' "$?" > "$logs/${1##*/}.rc"
}
