#!/usr/bin/env bash
# verify-suite.sh
# Runs every required check in .claude/verification.json once over the
# checkout's tree, the way the stop gate runs one (cwd, diffCommand with
# MYSPEC_BASE_REF, runIn with MYSPEC_CHECK_WORKDIR, the container-exec
# refusal in a linked worktree, a fresh MYSPEC_CHECK_RUN_ID per check, its
# cleanup after a timeout), and records what passed in the verify stamp
# (lib/stop-gate/stamp.sh). A check that passed on this tree before is not
# run again; nor is one with `paths` when no file that changed since its pass
# matches them. The stop gate reads the same stamp (docs/stop-gate.md R17).
#
# Usage: verify-suite.sh [--log <file>] [--root <dir>]
#   --log   write the run to <file>: `HEAD <sha>`, then per check
#           `## <name>: <command>`, its output and `exit <code>` (a reused
#           check: `exit 0 (reused ...)`)
#   --root  the checkout to verify (default: the cwd's)
#
# Prints one line per check and a summary. Exit 0 when every required check
# passed (or was reused), 1 when one failed, timed out or was refused, 2 on a
# usage or setup error. No cap below MYSPEC_SUITE_CAP_SECONDS (default 3600)
# per check: this is the controller's run, not the stop hook's.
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

usage() {
  echo "usage: verify-suite.sh [--log <file>] [--root <dir>]" >&2
  exit 2
}

LOG=""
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
CONFIG="$ROOT/.claude/verification.json"
if [ ! -f "$CONFIG" ]; then
  echo "verify-suite: no .claude/verification.json in $ROOT, nothing to run"
  exit 0
fi
case "$LOG" in ''|/*) ;; *) LOG="$START_DIR/$LOG" ;; esac

arm_init "$ROOT"
REPO_ROOT=$ROOT
ROOT_LABEL=""
ROOT_IS_LINKED=0
is_linked_worktree "$ROOT" && ROOT_IS_LINKED=1
base_ref
export MYSPEC_BASE_REF

# The files the checks get as MYSPEC_SESSION_FILES: everything the branch
# and the working tree changed against the base (uncommitted and untracked
# included), a superset of what any session on this branch wrote, so a
# per-file check scoped to them is not a vacuous pass the stop gate would
# then reuse.
branch_files() {
  {
    git -C "$ROOT" diff --name-only --no-renames "${MYSPEC_BASE_REF:-HEAD}" -- 2>/dev/null || true
    git -C "$ROOT" ls-files -o --exclude-standard 2>/dev/null || true
  } | grep -v '^\.claude/state/' | LC_ALL=C sort -u || true
}
MYSPEC_SESSION_FILES=$(branch_files)
export MYSPEC_SESSION_FILES

read_setting verification.checks "$ROOT" || { echo "verify-suite: the settings reader failed: ${SETTING_NOTES:-no reason given}" >&2; exit 2; }
CHECKS_JSON=$SETTING
read_setting verification.containers "$ROOT" || { echo "verify-suite: the settings reader failed: ${SETTING_NOTES:-no reason given}" >&2; exit 2; }
CONTAINERS_JSON=$SETTING

SUITE_CAP=3600
[[ ! "${MYSPEC_SUITE_CAP_SECONDS:-}" =~ ^[1-9][0-9]*$ ]] || SUITE_CAP=$MYSPEC_SUITE_CAP_SECONDS
gate_budget_init
run_init
trap 'checkout_unlock; run_cleanup_files' EXIT
# One run of the checks at a time per checkout, shared with the stop gate.
checkout_lock "$ROOT"

START=$(date +%s)
TREE=$(stamp_tree_key "$ROOT" || printf '')
# The previous stamp: which checks passed on which tree, and what changed
# since (a check with paths that match none of it is still a pass).
stamp_read "$ROOT"
OLD_TREE="" OLD_IDS="" CHANGED="" CHANGED_OK=0
if [ -n "$STAMP_JSON" ] && [ -n "$TREE" ] \
    && [ "$(printf '%s' "$STAMP_JSON" | jq -r '.root + "|" + .base')" = "$ROOT|$MYSPEC_BASE_REF" ]; then
  OLD_TREE=$(printf '%s' "$STAMP_JSON" | jq -r '.tree')
  OLD_IDS=$(printf '%s' "$STAMP_JSON" | jq -r '.checks[]')
  if [ "$OLD_TREE" = "$TREE" ]; then
    CHANGED_OK=1
  elif CHANGED=$(git -C "$ROOT" diff --name-only --no-renames "$OLD_TREE" "$TREE" -- 2>/dev/null); then
    CHANGED_OK=1
  fi
fi

# reusable <check json> <id> -> 0 when the check passed on the stamped tree
# and nothing that changed since can affect it: the same tree, or a usable
# `paths` that matches no changed file (R11's rule for what a check reads).
reusable() {
  local glob re alt="" f
  [ "$CHANGED_OK" -eq 1 ] || return 1
  grep -qxF "$2" <<< "$OLD_IDS" || return 1
  [ "$OLD_TREE" != "$TREE" ] || return 0
  printf '%s' "$1" | jq -e '.paths | type == "array" and length > 0 and all(.[]; type == "string")' >/dev/null 2>&1 || return 1
  while IFS= read -r glob; do
    re=$(glob_regex "$glob") || return 1
    alt="${alt:+$alt|}$re"
  done < <(printf '%s' "$1" | jq -r '.paths[]')
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    [[ "$f" =~ $alt ]] && return 1
  done <<< "$CHANGED"
  return 0
}

log() { [ -z "$LOG" ] || printf '%s\n' "$@" >> "$LOG"; }
if [ -n "$LOG" ]; then
  mkdir -p "$(dirname "$LOG")"
  : > "$LOG"
fi
log "HEAD $(git -C "$ROOT" rev-parse HEAD 2>/dev/null || printf 'none')"

PASSED_IDS=()
BAD=0 RAN=0 REUSED=0
count=$(printf '%s' "$CHECKS_JSON" | jq 'if type == "array" then length else 0 end')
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
    echo "reused  $name (passed on this tree, or on one whose changes its paths do not match)"
    log "## $name: $command" "exit 0 (reused: passed in the run of $(stamp_time "$(printf '%s' "$STAMP_JSON" | jq -r '.at | floor')"))"
    continue
  fi
  unset MYSPEC_CHECK_WORKDIR
  check_cwd "$check"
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
  run_capped "$SUITE_CAP" "$command" "$run_id"
  check_exit=$RUN_EXIT
  log "## $name: $command" "run id $run_id" "$RUN_OUTPUT"
  if [ "$check_exit" -eq 0 ]; then
    PASSED_IDS+=("$id")
    echo "passed  $name"
    log "exit 0"
  elif capped "$check_exit" "$RUN_ELAPSED" "$SUITE_CAP"; then
    BAD=1
    echo "timeout $name (after ${SUITE_CAP}s, result unknown)"
    log "exit timeout (${SUITE_CAP}s)"
    if [ -n "${cleanup// /}" ]; then
      run_capped "$CLEANUP_CAP_SECONDS" "$cleanup" "$run_id"
      log "cleanup exit $RUN_EXIT"
    fi
  else
    BAD=1
    echo "failed  $name (exit $check_exit)"
    log "exit $check_exit"
  fi
done

# Record only what this tree passed, and only when the run left the tree as
# it found it: a check that rewrites files (a formatter) or a write by
# someone else during the run would make the stamp describe another tree.
if [ -n "$TREE" ] && [ "$(stamp_tree_key "$ROOT" || printf '')" = "$TREE" ]; then
  stamp_record "$ROOT" "$START" "$TREE" "$MYSPEC_SESSION_FILES" ${PASSED_IDS[@]+"${PASSED_IDS[@]}"} \
    || echo "verify-suite: could not write the verify stamp; the next gate runs the checks again" >&2
else
  echo "verify-suite: no verify stamp recorded (the tree could not be keyed, or changed during the run)" >&2
fi

echo "Suite: $RAN ran, $REUSED reused, $([ "$BAD" -eq 0 ] && echo 'all passed' || echo 'not all passed')"
exit "$BAD"
