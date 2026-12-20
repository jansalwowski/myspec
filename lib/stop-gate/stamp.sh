#!/usr/bin/env bash
# stop-gate/stamp.sh
# lint: sourced under set -euo pipefail
# Sourced by hooks/verify-before-stop.sh and lib/verify-suite.sh, after
# lib/hook-core.sh, lib/session-event.sh, stop-gate/arm.sh and
# stop-gate/run.sh; never run. The verify stamp (R17): what a full run of the
# required checks by lib/verify-suite.sh passed on, so a later gate on the
# same tree does not run the suite again. Requirements: docs/stop-gate.md
# (R17) in the plugin repository. Tests: lib/tests/stop-gate-stamp.test.sh.
#
# One JSON file per checkout, beside the session files of its main checkout
# (<state>/verify-stamps/<cksum of the root>.json):
#   {root, at, tree, base, files, checks}
# at is when the run started (epoch seconds), tree the working tree's tree id
# (stamp_tree_key), base the MYSPEC_BASE_REF the checks saw, files the
# MYSPEC_SESSION_FILES they saw (repo-relative), and checks the ids
# (stamp_check_id) of the required checks that passed on that tree. A check
# that failed, timed out or was refused is never in it.
# shellcheck disable=SC2034

# stamp_file <root> -> the stamp's path for the checkout at <root>.
stamp_file() {
  local home dir
  home=$(session_home "$1") || home=$1
  dir=$(session_dir "$home") || return 1
  printf '%s/verify-stamps/%s.json\n' "${dir%/*}" "$(printf '%s' "$1" | cksum | cut -d' ' -f1)"
}

# stamp_tree_key <root> -> the tree id of the checkout's working tree, tracked
# and untracked files that git does not ignore, `.claude/state/` left out
# (the session files and this stamp live there). Written through a copy of
# the index, so the real one is untouched. Fails when it cannot be computed,
# and when a submodule has uncommitted content, which a tree id does not
# hold: no key, no stamp and no reuse.
stamp_tree_key() {
  local idx tmp tree status
  if [ -f "$1/.gitmodules" ]; then
    status=$(git -C "$1" status --porcelain=v2 --ignore-submodules=none 2>/dev/null) || return 1
    ! grep -Eq '^[12] .. S.(M.|.U)' <<< "$status" || return 1
  fi
  idx=$(cd "$1" && git rev-parse --git-path index 2>/dev/null) || return 1
  case "$idx" in /*) ;; *) idx="$1/$idx" ;; esac
  tmp=$(mktemp "${TMPDIR:-/tmp}/.myspec-stamp.XXXXXX") || return 1
  if [ -f "$idx" ]; then
    cp "$idx" "$tmp" 2>/dev/null || { rm -f "$tmp"; return 1; }
  else
    rm -f "$tmp"
  fi
  if ! tree=$(cd "$1" && GIT_INDEX_FILE="$tmp" git add -A -- . >/dev/null 2>&1 \
      && GIT_INDEX_FILE="$tmp" git rm -r -q --cached --ignore-unmatch -- .claude/state >/dev/null 2>&1 \
      && GIT_INDEX_FILE="$tmp" git write-tree 2>/dev/null); then
    rm -f "$tmp"
    return 1
  fi
  rm -f "$tmp"
  case "$tree" in ''|*[!0-9a-f]*) return 1 ;; esac
  printf '%s\n' "$tree"
}

# stamp_check_id <check json> -> an id for the check's definition and the
# containers map it may name: a changed command, diffCommand, cwd, paths or
# mount is another check.
stamp_check_id() {
  printf '%s\n%s' "$1" "${CONTAINERS_JSON:-}" | git hash-object --stdin
}

# stamp_read <root> -> STAMP_JSON (the stamp, or "" when there is none that
# parses).
stamp_read() {
  local f
  STAMP_JSON=""
  f=$(stamp_file "$1") || return 0
  [ -f "$f" ] || return 0
  STAMP_JSON=$(jq -c 'select(type == "object" and (.tree | type) == "string" and (.at | type) == "number"
    and (.checks | type) == "array" and (.files | type) == "array")' "$f" 2>/dev/null || printf '')
}

# stamp_record <root> <at> <tree> <files> <check id>... -> writes the stamp,
# replacing the last one. <files> holds one repo-relative path per line.
stamp_record() {
  local root="$1" at="$2" tree="$3" files="$4" f
  shift 4
  f=$(stamp_file "$root") || return 1
  mkdir -p "${f%/*}" 2>/dev/null || return 1
  if ! jq -nc --arg r "$root" --argjson at "$at" --arg t "$tree" --arg b "${MYSPEC_BASE_REF:-}" \
      --arg f "$files" '{root: $r, at: $at, tree: $t, base: $b,
        files: ($f | split("\n") | map(select(. != ""))), checks: $ARGS.positional}' \
      --args "$@" > "$f.$$" 2>/dev/null || ! mv -f "$f.$$" "$f"; then
    rm -f "$f.$$"
    return 1
  fi
}

# stamp_required_ids <config file> -> STAMP_IDS, one id per required check of
# the checkout's verification.json, through the settings reader the gate
# uses. Fails when the reader fails: the caller runs the checks, which
# reports it.
stamp_required_ids() {
  local root checks
  root=$(dirname "$(dirname "$1")")
  read_setting verification.checks "$root" || return 1
  checks=$SETTING
  read_setting verification.containers "$root" || return 1
  CONTAINERS_JSON=$SETTING
  STAMP_IDS=""
  while IFS= read -r check; do
    [ -n "$check" ] || continue
    STAMP_IDS+="$(stamp_check_id "$check")"$'\n'
  done < <(printf '%s' "$checks" | jq -c 'if type == "array" then .[] | select(.required == true) else empty end')
}

# stamp_covers <config file> -> 0 when the stamp of the checkout arm_root set
# up (REPO_ROOT) is evidence for this stop (R17), as a `verified` event
# recorded when that run started would be, and the tree is still the one it
# passed on:
# - it names this checkout, holds every required check and the same base ref;
# - no code write of this session in that checkout, or in a checkout nested
#   in it (another repository: a submodule, a plain clone), is dated at or
#   after its start; a linked worktree under it (a task worktree) is a
#   checkout of its own, armed and verified apart;
# - every code file the session wrote there was among the files the checks
#   saw (MYSPEC_SESSION_FILES), so a per-file check did not pass over an
#   empty list;
# - the working tree's tree id is the stamp's, or every path that differs is
#   a non-code file this session wrote there since the run started (a doc,
#   which does not re-arm the gate, R1). A merge, a pull, a branch switch or
#   another session's write changes the tree without a write of this
#   session, and the checks run.
# Fails closed: a session file it cannot read, or a tree it cannot key,
# runs the checks. Sets STAMP_NOTE for the stop message.
stamp_covers() {
  local at facts root nested=() tree cur diff
  STAMP_NOTE=""
  stamp_read "$REPO_ROOT"
  [ -n "$STAMP_JSON" ] || return 1
  stamp_required_ids "$1" || return 1
  [ -n "$STAMP_IDS" ] || return 1
  # The checkouts under this one that are another repository's.
  # shellcheck disable=SC2016 # jq programs: $ev and $r are jq's
  while IFS= read -r root; do
    [ -n "$root" ] || continue
    same_repo "$root" || nested+=("$root")
  done < <(session_query "$STATE_HOME" "$SESSION_ID" '
    [$ev[] | select(.t == "write" and (.root | type) == "string" and (.root | startswith($r + "/"))) | .root]
    | unique[]' --arg r "$REPO_ROOT")
  at=$(printf '%s' "$STAMP_JSON" | jq -r '.at | floor')
  # One pass over the session's writes in scope: the latest code write, the
  # code files, and the other files written since the run started, as
  # repo-relative paths.
  # shellcheck disable=SC2016
  facts=$(session_query "$STATE_HOME" "$SESSION_ID" '
    [$ev[] | select(.t == "write" and (.root | type) == "string" and (.rel | type) == "string")
      | . as $w | select($w.root == $r or any($nested[]; . == $w.root))
      | . + {path: (if .root == $r then .rel else (.root | ltrimstr($r + "/")) + "/" + .rel end)}]
    | {last: (map(select(.kind == "code") | (.at | numbers) // 1e18) | max // 0),
       files: map(select(.kind == "code") | .path),
       docs: map(select(.kind != "code" and ((.at | numbers) // -1) >= $at) | .path)}
    | tojson' --arg r "$REPO_ROOT" --argjson at "$at" \
    --argjson nested "$(printf '%s\n' ${nested[@]+"${nested[@]}"} | jq -R . | jq -sc 'map(select(. != ""))')")
  # The hook runs this only for an armed checkout, so the session file has a
  # write: no answer is a failed read.
  [ -n "$facts" ] || return 1
  tree=$(printf '%s' "$STAMP_JSON" | jq -r --arg r "$REPO_ROOT" --arg b "${MYSPEC_BASE_REF:-}" --arg ids "$STAMP_IDS" --argjson s "$facts" '
    select(.root == $r and .base == $b and ($s.last < .at)
      and (($ids | split("\n") | map(select(. != ""))) - .checks | length) == 0
      and ($s.files - .files | length) == 0) | .tree' 2>/dev/null) || return 1
  [ -n "$tree" ] || return 1
  cur=$(stamp_tree_key "$REPO_ROOT") || return 1
  if [ "$cur" != "$tree" ]; then
    diff=$(git_paths "$REPO_ROOT" diff --name-only -z --no-renames "$tree" "$cur" --) || return 1
    printf '%s' "$facts" | jq -e --arg d "$diff" '($d | split("\n") | map(select(. != ""))) - .docs | length == 0' >/dev/null 2>&1 || return 1
  fi
  STAMP_NOTE="Suite reused$ROOT_LABEL: every required check passed in a lib/verify-suite.sh run started at $(stamp_time "$at") on this tree, after this session's last code write there, so the checks did not run again."
}

# git_paths <dir> <git args, -z among them> -> the paths git lists, one per
# line and unquoted (a non-ASCII name as it is). Fails when git fails or a
# path holds a newline, which a line list cannot carry.
git_paths() {
  local dir=$1 tmp p rc=0
  shift
  tmp=$(mktemp "${TMPDIR:-/tmp}/.myspec-paths.XXXXXX") || return 1
  git -C "$dir" "$@" > "$tmp" 2>/dev/null || rc=1
  while IFS= read -r -d '' p; do
    case "$p" in
      *$'\n'*) rc=1 ;;
      *) printf '%s\n' "$p" ;;
    esac
  done < "$tmp"
  rm -f "$tmp"
  return "$rc"
}

# The verify-suite lock (R17): one lib/verify-suite.sh run per checkout at a
# time, kept apart from the stop gate's own lock (run.sh checkout_lock).
# lock_dir_for <root> <kind> -> <state dir>/locks/<kind>-<cksum of root>.
lock_dir_for() {
  local home dir
  home=$(session_home "$1") || home=$1
  dir=$(session_dir "$home") || return 1
  printf '%s/locks/%s-%s\n' "${dir%/*}" "$2" "$(printf '%s' "$1" | cksum | cut -d' ' -f1)"
}

# live_holder <lock dir> -> 0 when the lock is held by a running process.
live_holder() {
  local pid
  [ -d "$1" ] || return 1
  pid=$(cat "$1/pid" 2>/dev/null || printf '')
  [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null
}

# suite_lock <root> -> waits while another verify-suite holds the checkout,
# takes over a lock whose holder is gone, holds it for the calling script
# ($$, the same in a command substitution) and prints its directory.
suite_lock() {
  local dir said=0
  dir=$(lock_dir_for "$1" suite) || return 1
  mkdir -p "${dir%/*}" 2>/dev/null || return 1
  while ! mkdir "$dir" 2>/dev/null; do
    if ! live_holder "$dir"; then
      rm -rf "$dir"
      continue
    fi
    [ "$said" -eq 1 ] || echo "verify-suite: another verify-suite run holds $1; waiting for it" >&2
    said=1
    sleep 1
  done
  printf '%s\n' "$$" > "$dir/pid"
  printf '%s\n' "$dir"
}

# suite_running <root> -> 0 while a live verify-suite run holds the checkout.
suite_running() {
  local dir
  dir=$(lock_dir_for "$1" suite) || return 1
  live_holder "$dir"
}

# gate_wait <root> -> waits until no stop gate is running the checks in the
# checkout (its lock, run.sh checkout_lock), at most GATE_WAIT_SECONDS (400:
# the gate's budget and its harness timeout are below that, so a lock held
# longer belongs to a hung hook).
GATE_WAIT_SECONDS=400
gate_wait() {
  local dir waited=0
  dir=$(lock_dir_for "$1" verify) || return 0
  while live_holder "$dir" && [ "$waited" -lt "$GATE_WAIT_SECONDS" ]; do
    [ "$waited" -gt 0 ] || echo "verify-suite: a stop gate is running the checks in $1; waiting for it" >&2
    sleep 1
    waited=$((waited + 1))
  done
}

# stamp_time <epoch> -> HH:MM:SSZ (BSD date, then GNU date, then the number).
stamp_time() {
  date -u -r "$1" +%H:%M:%SZ 2>/dev/null || date -u -d "@$1" +%H:%M:%SZ 2>/dev/null || printf '%s\n' "$1"
}
