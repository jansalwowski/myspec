#!/usr/bin/env bash
# verify-suite.sh
# Runs every required check in .claude/verification.json once over the
# checkout's tree, the way the stop gate runs one (cwd, diffCommand with
# MYSPEC_BASE_REF, runIn with MYSPEC_CHECK_WORKDIR, the container-exec
# refusal in a linked worktree, a fresh MYSPEC_CHECK_RUN_ID per check, its
# cleanup after a timeout), and records what passed in the verify stamp
# (lib/stop-gate/stamp.sh). A check that passed on this tree before is not
# run again; nor is one with `paths` when no file that changed since its pass
# matches them, nor one without `paths` when every change is under the
# checkout's ${aiDir}/. The stop gate reads the same stamp (docs/stop-gate.md
# R17). With no .claude/verification.json, a linked worktree runs its main
# checkout's checks, as the stop gate does (R3a).
#
# Usage: verify-suite.sh [--log <file>] [--root <dir>]
#   --log   write the run to <file>: `HEAD <sha>`, then per check
#           `## <name>: <command>`, its output and `exit <code>` (a reused
#           check: `exit 0 (reused ...)`)
#   --root  the checkout to verify (default: the cwd's)
#
# Each check's time goes to the slow check ledger (lib/health-watch.sh), and a
# `slow` line follows a check that took twice its usual time or longer, or
# that is slow again (docs/health-watch.md).
#
# Prints one line per check with its time, the last 40 lines of a failed check's output
# when there is no --log, and a summary. Exit 0 when every required check
# passed (or was reused), 1 when one failed, timed out or was refused, 2 on a
# usage or setup error, 143 when a signal stopped it. Each check runs in its
# own process group under MYSPEC_SUITE_CAP_SECONDS (default 3600), not the
# stop hook's 120 s cap: this is the controller's run. TERM, INT or HUP (the
# Bash tool's time cap) kills the running check's group and runs its
# cleanup; SIGKILL cannot be caught, so run a long suite in the background.
# Tests: lib/tests/verify-suite.test.sh.

set -euo pipefail

LIB_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=lib/hook-core.sh
. "$LIB_DIR/hook-core.sh"
# shellcheck source=lib/session-event.sh
. "$LIB_DIR/session-event.sh"
# shellcheck source=lib/stop-gate/arm.sh
. "$LIB_DIR/stop-gate/arm.sh"
# shellcheck source=lib/stop-gate/run.sh
. "$LIB_DIR/stop-gate/run.sh"
# shellcheck source=lib/stop-gate/stamp.sh
. "$LIB_DIR/stop-gate/stamp.sh"
# shellcheck source=lib/health-watch.sh
. "$LIB_DIR/health-watch.sh"

usage() {
  echo "usage: verify-suite.sh [--log <file>] [--root <dir>]" >&2
  exit 2
}

LOG=""
CALLER_DIR=$PWD
START_DIR=$PWD
while [ $# -gt 0 ]; do
  case "$1" in
    --log) [ $# -ge 2 ] || usage; LOG=$2; shift 2 ;;
    --root) [ $# -ge 2 ] || usage; START_DIR=$2; shift 2 ;;
    *) usage ;;
  esac
done
command -v jq >/dev/null 2>&1 || { echo "verify-suite: jq is required" >&2; exit 2; }
ROOT=$(cd "$START_DIR" 2>/dev/null && git rev-parse --show-toplevel 2>/dev/null) || { echo "verify-suite: $START_DIR is in no git checkout" >&2; exit 2; }
ROOT=$(cd "$ROOT" && pwd -P)
# A relative --log is the caller's, not --root's: a log inside the checkout
# would change the tree the run keys.
case "$LOG" in ''|/*) ;; *) LOG="$CALLER_DIR/$LOG" ;; esac

arm_init "$ROOT"
REPO_ROOT=$ROOT
ROOT_LABEL=""
ROOT_IS_LINKED=0
is_linked_worktree "$ROOT" && ROOT_IS_LINKED=1
# The checks, as the stop gate finds them (R3a): the checkout's own
# .claude/verification.json, else its main checkout's, so a linked worktree
# whose branch does not carry the file still runs the suite.
CONFIG="$ROOT/.claude/verification.json"
if [ ! -f "$CONFIG" ] && [ "$ROOT_IS_LINKED" -eq 1 ] && HOME_ROOT=$(session_home "$ROOT") \
    && [ -f "$HOME_ROOT/.claude/verification.json" ]; then
  CONFIG="$HOME_ROOT/.claude/verification.json"
fi
if [ ! -f "$CONFIG" ]; then
  echo "verify-suite: no .claude/verification.json in $ROOT or its main checkout, nothing to run"
  exit 0
fi
CONFIG_ROOT=$(dirname "$(dirname "$CONFIG")")

# The files the checks get as MYSPEC_SESSION_FILES: everything the branch
# and the working tree changed against the base (uncommitted and untracked
# included), a superset of what any session on this branch wrote, so a
# per-file check scoped to them is not a vacuous pass the stop gate would
# then reuse.
# Listed with -z (git_paths), so a non-ASCII name is not quoted.
branch_files() {
  {
    git_paths "$ROOT" diff --name-only -z --no-renames --diff-filter=d "${MYSPEC_BASE_REF:-HEAD}" -- || true
    git_paths "$ROOT" ls-files -o -z --exclude-standard || true
  } | grep -v '^\.claude/state/' | LC_ALL=C sort -u || true
}

SUITE_CAP=3600
[[ ! "${MYSPEC_SUITE_CAP_SECONDS:-}" =~ ^[1-9][0-9]*$ ]] || SUITE_CAP=$MYSPEC_SUITE_CAP_SECONDS
# One verify-suite run at a time per checkout (R17). It does not hold the
# stop gate's lock: a suite can run for many minutes, and a stop waiting on
# it would spend its budget and block. The stop gate instead refuses to run
# beside a live suite (suite_running), and the suite waits for a stop
# gate's run to end before it starts, so the two never run checks at once.
SUITE_LOCK=""
SUITE_CHILD=""
SUITE_WATCH=""
# shellcheck disable=SC2317,SC2329 # called from the EXIT trap
suite_finish() {
  [ -z "$SUITE_WATCH" ] || kill -KILL -- "-$SUITE_WATCH" 2>/dev/null || true
  # Only a lock still ours: one taken over after this run's pid looked dead
  # (a reused pid) is another run's.
  [ -z "$SUITE_LOCK" ] || [ "$(cat "$SUITE_LOCK/pid" 2>/dev/null)" != "$$" ] || rm -rf "$SUITE_LOCK"
  rm -f "${RUN_OUT:-}" "${RUN_SENTINEL:-}" "${CHECK_FILES_FILE:-}" "${LISTING:-}" "${LISTING:+$LISTING.after}"
}
trap 'suite_finish' EXIT
SUITE_LOCK=$(suite_lock "$ROOT") || { echo "verify-suite: could not take the suite lock for $ROOT" >&2; exit 2; }
gate_wait "$ROOT"

# Everything the run is about is read now, under the lock and after any stop
# gate's run: the base ref, the exported files, the checks and the tree key
# describe one moment.
START=$(date +%s)
base_ref
export MYSPEC_BASE_REF
# Handed to each check by check_files_env (run.sh), never exported for the
# whole script: a large branch would make every command it runs fail with
# E2BIG (one environment string is capped at 128 KiB on Linux).
MYSPEC_SESSION_FILES=$(branch_files)
read_setting verification.checks "$CONFIG_ROOT" || { echo "verify-suite: the settings reader failed: ${SETTING_NOTES:-no reason given}" >&2; exit 2; }
CHECKS_JSON=$SETTING
read_setting verification.containers "$CONFIG_ROOT" || { echo "verify-suite: the settings reader failed: ${SETTING_NOTES:-no reason given}" >&2; exit 2; }
CONTAINERS_JSON=$SETTING
LISTING=$(mktemp "${TMPDIR:-/tmp}/.myspec-suite-list.XXXXXX")
TREE=$(stamp_tree_key "$ROOT" "$LISTING" || printf '')
# The previous stamp: which checks passed on which tree, and what changed
# since (stamp_check_reusable decides what a change lets a check keep).
stamp_read "$ROOT"
OLD_TREE="" OLD_IDS="" CHANGED="" CHANGED_OK=0 AIDIR_ONLY=0 GITLINK_CHANGED=0
if [ -n "$STAMP_JSON" ] && [ -n "$TREE" ] \
    && [ "$(printf '%s' "$STAMP_JSON" | jq -r '.root + "|" + .base')" = "$ROOT|$MYSPEC_BASE_REF" ]; then
  OLD_TREE=$(printf '%s' "$STAMP_JSON" | jq -r '.tree')
  OLD_IDS=$(printf '%s' "$STAMP_JSON" | jq -r '.checks[]')
  if [ "$OLD_TREE" = "$TREE" ]; then
    CHANGED_OK=1
  elif stamp_changed "$ROOT" "$OLD_TREE" "$LISTING"; then
    CHANGED=$STAMP_CHANGED GITLINK_CHANGED=$STAMP_GITLINK
    CHANGED_OK=1
    ! stamp_aidir_only "$ROOT" "$CHANGED" || AIDIR_ONLY=1
  fi
fi

# reusable <check json> <id> -> 0 when the check passed on the stamped tree
# and nothing that changed since can affect it (stamp_check_reusable).
reusable() {
  [ "$CHANGED_OK" -eq 1 ] || return 1
  grep -qxF "$2" <<< "$OLD_IDS" || return 1
  [ "$OLD_TREE" != "$TREE" ] || return 0
  [ "$GITLINK_CHANGED" -eq 0 ] || return 1
  stamp_check_reusable "$1" "$CHANGED" "$AIDIR_ONLY"
}

# run_check <cap seconds> <command> <run id> -> RUN_EXIT, RUN_OUTPUT and
# TIMED_OUT (1 when the cap ended it). The command runs in its own process
# group (job control), from the checkout root or its cwd, so a timeout and a
# signal to this script (the Bash tool's cap, an interrupt) kill the whole
# group, workers included. A watchdog in a second group enforces the cap.
RUN_OUT=$(mktemp "${TMPDIR:-/tmp}/.myspec-suite-out.XXXXXX")
RUN_SENTINEL=$(mktemp "${TMPDIR:-/tmp}/.myspec-suite-cap.XXXXXX")
run_check() {
  rm -f "$RUN_SENTINEL"
  RUN_EXIT=0
  rm -f "${CHECK_FILES_FILE:-}"
  CHECK_FILES_BIG=0
  check_files_prepare "$CHECK_CWD" || CHECK_FILES_FILE=""
  [ "$CHECK_FILES_BIG" -eq 0 ] || echo "note: $CHECK_FILES_NOTE"
  set -m
  (cd "$ROOT${CHECK_CWD:+/$CHECK_CWD}" && check_files_env \
    && MYSPEC_STOP_HOOK_ACTIVE=1 MYSPEC_CHECK_RUN_ID="$3" exec bash -c "$2") > "$RUN_OUT" 2>&1 < /dev/null &
  SUITE_CHILD=$!
  # The watchdog runs one fork down, in the group of a subshell that exits at
  # once: killing that group later reaps nothing of this shell's, so bash
  # prints no job report for it.
  ( (sleep "$1"; : > "$RUN_SENTINEL"; kill -TERM -- "-$SUITE_CHILD" 2>/dev/null; sleep 5; kill -KILL -- "-$SUITE_CHILD" 2>/dev/null) > /dev/null 2>&1 < /dev/null & ) &
  SUITE_WATCH=$!
  set +m
  wait "$SUITE_CHILD" || RUN_EXIT=$?
  # Whatever the check left in its group (a server started with &) goes too.
  kill -KILL -- "-$SUITE_CHILD" 2>/dev/null || true
  kill -KILL -- "-$SUITE_WATCH" 2>/dev/null || true
  SUITE_CHILD="" SUITE_WATCH=""
  TIMED_OUT=0
  [ ! -f "$RUN_SENTINEL" ] || TIMED_OUT=1
  RUN_OUTPUT=$(cat "$RUN_OUT")
}

# A signal (the Bash tool's time cap, an interrupt) kills the running check's
# group and runs its cleanup, so no work is left behind; nothing is recorded.
# shellcheck disable=SC2317,SC2329 # called from the signal trap
on_signal() {
  trap - TERM INT HUP
  [ -z "$SUITE_WATCH" ] || kill -KILL -- "-$SUITE_WATCH" 2>/dev/null || true
  SUITE_WATCH=""
  if [ -n "$SUITE_CHILD" ]; then
    kill -TERM -- "-$SUITE_CHILD" 2>/dev/null || true
    sleep 1
    kill -KILL -- "-$SUITE_CHILD" 2>/dev/null || true
    SUITE_CHILD=""
    echo "verify-suite: interrupted; killed the running check (run id ${CUR_RUN_ID:-?})" >&2
    if [ -n "${CUR_CLEANUP// /}" ]; then
      run_check "$CLEANUP_CAP" "$CUR_CLEANUP" "$CUR_RUN_ID"
      echo "verify-suite: its cleanup exited $RUN_EXIT" >&2
    fi
  fi
  exit 143
}
trap 'on_signal' TERM INT HUP
CLEANUP_CAP=30
CHECK_FILES_FILE=""

log() { [ -z "$LOG" ] || printf '%s\n' "$@" >> "$LOG"; }
# tail_out -> the last 40 lines of the check's output, for the terminal when
# no log keeps them.
tail_out() { [ -n "$LOG" ] || printf '%s\n' "$RUN_OUTPUT" | tail -40 | sed 's/^/    /'; }
if [ -n "$LOG" ]; then
  mkdir -p "$(dirname "$LOG")"
  : > "$LOG"
fi
log "HEAD $(git -C "$ROOT" rev-parse HEAD 2>/dev/null || printf 'none')"

# check_time <command> <exit> -> records the check's time (ELAPSED, from 5 s)
# and prints the `slow` line when there is one to print.
check_time() {
  local ms=$((ELAPSED * 1000)) took usual total
  [ "$ELAPSED" -ge 5 ] || return 0
  hw_init "$(session_home "$ROOT")" "$ROOT" || return 0
  hw_roots "$ROOT"
  hw_key "$1" "$ROOT${CHECK_CWD:+/$CHECK_CWD}" || return 0
  [ -n "$HW_ALL" ] || return 0
  hw_history "$HW_ALL"
  hw_record "$ROOT" "$HW_ALL" "$ms" "$2" suite "${CLAUDE_CODE_SESSION_ID:-}" 2>/dev/null || return 0
  hw_duration_to took "$ms"
  if hw_slower "$ms" 10000; then
    hw_duration_to usual "$HW_USUAL_MS"
    echo "slow    $name: $took is $HW_RATIO times its usual $usual (median of $HW_COUNTED $HW_BASIS)"
  elif [ "$ms" -ge "$HW_LIMIT_MS" ] && [ "$HW_RUNS" -gt 0 ]; then
    hw_duration_to total $((HW_TOTAL_MS + ms))
    echo "slow    $name: $took, after $HW_RUNS earlier slow run(s) in the last 7 days, $total in total"
  fi
}

PASSED_IDS=()
BAD=0 RAN=0 REUSED=0
count=$(printf '%s' "$CHECKS_JSON" | jq 'if type == "array" then length else 0 end')
parse_checks || { echo "verify-suite: jq could not read the checks, so none ran: $PARSE_ERROR" >&2; exit 2; }
for ((i = 0; i < count; i++)); do
  check=$(printf '%s' "$CHECKS_JSON" | jq -c ".[$i]")
  [ "$(printf '%s' "$check" | jq -r '.required')" = "true" ] || continue
  name=$(printf '%s' "$check" | jq -r '.name')
  command=$(printf '%s' "$check" | jq -r '.command')
  diff_command=$(printf '%s' "$check" | jq -r '.diffCommand // ""')
  cleanup=$(printf '%s' "$check" | jq -r '.cleanup // ""')
  run_in=$(printf '%s' "$check" | jq -r '.runIn // empty | if type == "string" then . else "\(.)" end')
  id=$(stamp_check_id "$check")
  if [ -n "${diff_command// /}" ] && [ -n "$MYSPEC_BASE_REF" ]; then
    command="$diff_command"
  fi
  if reusable "$check" "$id"; then
    REUSED=$((REUSED + 1))
    PASSED_IDS+=("$id")
    echo "reused  $name (passed on this tree, or on one whose changes cannot affect it: none its paths match, or only under the aiDir for a check without paths)"
    log "## $name: $command" "exit 0 (reused: passed in the run of $(stamp_time "$(printf '%s' "$STAMP_JSON" | jq -r '.at | floor')"))"
    continue
  fi
  unset MYSPEC_CHECK_WORKDIR
  check_cwd "$i"
  refused=""
  if [ -n "$CHECK_CWD" ] && [ ! -d "$ROOT/$CHECK_CWD" ]; then
    refused="cwd $CHECK_CWD is not a directory in $ROOT"
  elif [ -n "$run_in" ]; then
    if check_workdir "$ROOT" "$run_in" "$CHECK_CWD"; then
      export MYSPEC_CHECK_WORKDIR="$CHECK_WORKDIR"
    else
      refused="runIn $run_in: $REFUSE_REASON"
    fi
  elif [ "$ROOT_IS_LINKED" -eq 1 ] && container_exec_form "$command"; then
    refused="a container exec without runIn in a linked worktree would run in another checkout's tree"
  fi
  if [ -n "$refused" ]; then
    BAD=1
    echo "refused $name: $refused"
    log "## $name: $command" "not run: $refused" "exit refused"
    continue
  fi
  RAN=$((RAN + 1))
  run_id="myspec-suite-$(date +%s)-$$-$i"
  CUR_RUN_ID=$run_id CUR_CLEANUP=$cleanup
  ELAPSED=$(date +%s)
  run_check "$SUITE_CAP" "$command" "$run_id"
  ELAPSED=$(($(date +%s) - ELAPSED))
  CUR_RUN_ID="" CUR_CLEANUP=""
  check_exit=$RUN_EXIT
  log "## $name: $command" "run id $run_id" "$RUN_OUTPUT"
  timed_out=$TIMED_OUT
  if [ "$check_exit" -eq 0 ]; then
    PASSED_IDS+=("$id")
    echo "passed  $name after ${ELAPSED}s"
    log "exit 0"
  elif [ "$TIMED_OUT" -eq 1 ]; then
    BAD=1
    echo "timeout $name (after ${SUITE_CAP}s, result unknown, run id $run_id)${LOG:+, output in $LOG}"
    tail_out
    log "exit timeout (${SUITE_CAP}s)"
    if [ -n "${cleanup// /}" ]; then
      run_check "$CLEANUP_CAP" "$cleanup" "$run_id"
      echo "        cleanup exited $RUN_EXIT"
      log "cleanup exit $RUN_EXIT"
    fi
  else
    BAD=1
    echo "failed  $name (exit $check_exit) after ${ELAPSED}s${LOG:+, output in $LOG}"
    tail_out
    log "exit $check_exit"
  fi
  [ "$timed_out" -eq 0 ] || check_exit="timeout"
  check_time "$command" "$check_exit" || true
done

# Record only what this tree passed, and only when the run left the tree as
# it found it: a check that rewrites files (a formatter) or a write by
# someone else during the run would make the stamp describe another tree.
if [ -n "$TREE" ] && [ "$(stamp_tree_key "$ROOT" "$LISTING.after" || printf '')" = "$TREE" ]; then
  stamp_record "$ROOT" "$START" "$TREE" "$MYSPEC_SESSION_FILES" "$LISTING" ${PASSED_IDS[@]+"${PASSED_IDS[@]}"} \
    || echo "verify-suite: could not write the verify stamp; the next gate runs the checks again" >&2
else
  echo "verify-suite: no verify stamp recorded (the tree could not be keyed, or changed during the run)" >&2
fi

echo "Suite: $RAN ran, $REUSED reused, $([ "$BAD" -eq 0 ] && echo 'all passed' || echo 'not all passed')"
exit "$BAD"
