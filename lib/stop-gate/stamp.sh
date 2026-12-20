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
# up (REPO_ROOT) is evidence for this stop, as a `verified` event recorded
# when that run started would be (R17): it holds every required check and
# the same base ref, no code write of this session in that checkout, or in a
# checkout nested in it, came at or after its start, and every code file the
# session wrote there was among the files the checks saw
# (MYSPEC_SESSION_FILES), so a per-file check did not pass over an empty
# list. Sets STAMP_NOTE for the stop message.
stamp_covers() {
  local at facts
  STAMP_NOTE=""
  stamp_read "$REPO_ROOT"
  [ -n "$STAMP_JSON" ] || return 1
  stamp_required_ids "$1" || return 1
  [ -n "$STAMP_IDS" ] || return 1
  at=$(printf '%s' "$STAMP_JSON" | jq -r '.at | floor')
  # One pass over the session's code writes here: the latest time, then the
  # repo-relative paths.
  # shellcheck disable=SC2016 # a jq program: $ev and $r are jq's
  facts=$(session_query "$STATE_HOME" "$SESSION_ID" '
    [$ev[] | select(.t == "write" and .kind == "code" and (.root | type) == "string" and (.rel | type) == "string"
      and (.root == $r or (.root | startswith($r + "/"))))]
    | {last: (map((.at | numbers) // 1e18) | max // 0),
       files: map(if .root == $r then .rel else (.root | ltrimstr($r + "/")) + "/" + .rel end)}
    | tojson' --arg r "$REPO_ROOT")
  [ -n "$facts" ] || facts='{"last":0,"files":[]}'
  printf '%s' "$STAMP_JSON" | jq -e --arg r "$REPO_ROOT" --arg b "${MYSPEC_BASE_REF:-}" --arg ids "$STAMP_IDS" --argjson s "$facts" '
    .root == $r and .base == $b and ($s.last < .at)
    and (($ids | split("\n") | map(select(. != ""))) - .checks | length) == 0
    and ($s.files - .files | length) == 0' >/dev/null 2>&1 || return 1
  STAMP_NOTE="Suite reused$ROOT_LABEL: every required check passed in a lib/verify-suite.sh run started at $(stamp_time "$at"), after this session's last code write there, so the checks did not run again."
}

# stamp_time <epoch> -> HH:MM:SSZ (BSD date, then GNU date, then the number).
stamp_time() {
  date -u -r "$1" +%H:%M:%SZ 2>/dev/null || date -u -d "@$1" +%H:%M:%SZ 2>/dev/null || printf '%s\n' "$1"
}
