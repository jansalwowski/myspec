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
# at is when the run started (epoch seconds), tree the working tree's key
# (stamp_tree_key; its listing is kept beside the stamp as <cksum>.list, so a
# later run can name the paths that changed), base the MYSPEC_BASE_REF the checks saw, files the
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

# stamp_tree_key <root> [listing file] -> a key for the checkout's working
# tree: the hash of `git ls-files -s` over a copy of its index updated to the
# working tree, tracked and untracked files that git does not ignore,
# `.claude/state/` left out (the session files and this stamp live there).
# With a listing file, also writes that listing there (NUL-separated
# entries), which stamp_list_diff compares later. The blob ids come from
# `update-index --info-only`, so no object is written to the repository: a
# large untracked file costs a hash, not a copy. Fails when it cannot be
# computed, and when a nested repository (a gitlink: a submodule, a plain or
# embedded clone) has uncommitted or untracked content, which its commit id
# does not hold: no key, no stamp and no reuse.
stamp_tree_key() {
  local root=$1 idx tmp list p key st flags rc=0
  # An entry marked skip-worktree or assume-unchanged (`ls-files -v` tag S
  # or a lowercase letter) hides its edits from the index: no key.
  flags=$(git -C "$root" ls-files -v 2>/dev/null) || return 1
  if grep -q '^[a-zS] ' <<< "$flags"; then
    return 1
  fi
  idx=$(cd "$root" && git rev-parse --git-path index 2>/dev/null) || return 1
  case "$idx" in /*) ;; *) idx="$root/$idx" ;; esac
  tmp=$(mktemp "${TMPDIR:-/tmp}/.myspec-stamp.XXXXXX") || return 1
  list="$tmp.list"
  if [ -f "$idx" ]; then
    cp "$idx" "$tmp" 2>/dev/null || { rm -f "$tmp"; return 1; }
  else
    rm -f "$tmp"
  fi
  (
    cd "$root" || exit 1
    export GIT_INDEX_FILE="$tmp"
    git update-index -q --refresh >/dev/null 2>&1 || true
    # The paths that differ from the index: changed or deleted tracked
    # files, then untracked ones (an embedded repository as "dir/").
    { git diff-files --name-only -z && git ls-files -o -z --exclude-standard; } > "$list" || exit 1
    while IFS= read -r -d '' p; do
      case "$p" in *$'\n'*) exit 1 ;; esac
      printf '%s\0' "${p%/}"
    done < "$list" | git update-index --add --remove --info-only -z --stdin >/dev/null 2>&1 || exit 1
    git ls-files -z -- .claude/state | git update-index --force-remove -z --stdin >/dev/null 2>&1 || exit 1
    git ls-files -s -z > "$list" || exit 1
  ) || rc=1
  rm -f "$tmp"
  [ "$rc" -eq 0 ] || { rm -f "$list"; return 1; }
  # Every gitlink (mode 160000: a submodule, a committed or untracked nested
  # clone) that is checked out must be clean: its uncommitted and untracked
  # files are not in the key.
  while IFS= read -r p; do
    if [ -z "$p" ] || [ ! -e "$root/$p/.git" ]; then continue; fi
    if ! st=$(git -C "$root/$p" status --porcelain 2>/dev/null) || [ -n "$st" ]; then
      rc=1
      break
    fi
  done < <(tr '\0' '\n' < "$list" | LC_ALL=C awk 'sub(/^160000 [0-9a-f]+ [0-9]+\t/, "")')
  if [ "$rc" -eq 0 ]; then
    key=$(git hash-object --stdin < "$list") || rc=1
  fi
  if [ "$rc" -eq 0 ] && [ -n "${2:-}" ]; then
    mv -f "$list" "$2" || rc=1
  fi
  rm -f "$list"
  [ "$rc" -eq 0 ] || return 1
  printf '%s\n' "$key"
}

# stamp_list_diff <old listing> <new listing> -> the paths whose entry (mode,
# blob id or presence) differs between two stamp_tree_key listings, one per
# line. Fails when either cannot be read.
stamp_list_diff() {
  local a b rc=0
  [ -f "$1" ] && [ -f "$2" ] || return 1
  a=$(mktemp "${TMPDIR:-/tmp}/.myspec-ldiff.XXXXXX") || return 1
  b="$a.b"
  if tr '\0' '\n' < "$1" | LC_ALL=C sort > "$a" && tr '\0' '\n' < "$2" | LC_ALL=C sort > "$b"; then
    LC_ALL=C comm -3 "$a" "$b" | LC_ALL=C awk '{ sub(/^\t/, ""); print substr($0, index($0, "\t") + 1) }' | LC_ALL=C sort -u || rc=1
  else
    rc=1
  fi
  rm -f "$a" "$b"
  return "$rc"
}

# stamp_aidir_only <root> <paths, one per line> -> 0 when every path is a
# non-code file under the checkout's ${aiDir}/ (ai_dir in hook-core.sh):
# feature docs, plans and logs, the only difference R17 lets a stamp
# outlive. Code is what mark-code-changed.sh records as code: its CODE_EXT
# extensions, read from the hook, and the checkout's
# hooks.markCodeChanged.extraCodeExtensions (its ignorePaths are not
# applied: an ignored code file still reruns the checks). An aiDir that is
# absolute or climbs out of the checkout allows nothing, and so does a hook
# whose extensions cannot be read.
case "${BASH_SOURCE[0]}" in
  */*) STAMP_LIB_DIR=$(cd "${BASH_SOURCE[0]%/*}/" && pwd) ;;
  *) STAMP_LIB_DIR=$PWD ;;
esac
stamp_aidir_only() {
  local ai f e code_ext extra=()
  ai=$(ai_dir "$1" 2>/dev/null) || return 1
  case "$ai" in ''|.|/*|..|../*|*/..|*/../*) return 1 ;; esac
  code_ext=$(sed -n "s/^CODE_EXT='\(.*\)'\$/\1/p" "$STAMP_LIB_DIR/../../hooks/mark-code-changed.sh" 2>/dev/null) || return 1
  [ -n "$code_ext" ] || return 1
  if read_setting hooks.markCodeChanged "$1"; then
    while IFS= read -r e; do
      [ -z "$e" ] || extra+=("${e#.}")
    done < <(json_key_strings "$SETTING" extraCodeExtensions)
  fi
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    case "$f" in "$ai"/*) ;; *) return 1 ;; esac
    [[ ! "$f" =~ \.${code_ext}$ ]] || return 1
    for e in ${extra[@]+"${extra[@]}"}; do
      case "$f" in *."$e") return 1 ;; esac
    done
  done <<< "$2"
}

# stamp_check_id <check json> -> an id for the check's definition and the
# containers map it may name: a changed command, diffCommand, cwd, paths or
# mount is another check.
stamp_check_id() {
  printf '%s\n%s' "$1" "${CONTAINERS_JSON:-}" | git hash-object --stdin
}

# stamp_node -> 0 when the reads below go through node, not jq: no jq and
# Node.js 18 or later (json_tool; lib/json-read.mjs, #830). Only the stop
# gate's reads have a node twin; lib/verify-suite.sh needs jq.
stamp_node() {
  json_tool && [ "$JSON_TOOL" = node ]
}

# stamp_read <root> -> STAMP_JSON (the stamp, or "" when there is none that
# parses).
stamp_read() {
  local f
  STAMP_JSON=""
  f=$(stamp_file "$1") || return 0
  [ -f "$f" ] || return 0
  if stamp_node; then
    STAMP_JSON=$(node "$HOOK_LIB/json-read.mjs" stamp "$f" 2>/dev/null || printf '')
    return 0
  fi
  STAMP_JSON=$(jq -c 'select(type == "object" and (.tree | type) == "string" and (.at | type) == "number"
    and (.checks | type) == "array" and (.files | type) == "array")' "$f" 2>/dev/null || printf '')
}

# stamp_record <root> <at> <key> <files> <listing> <check id>... -> writes
# the stamp, replacing the last one, and keeps the key's listing beside it
# (<stamp>.list). <files> holds one repo-relative path per line.
stamp_record() {
  local root="$1" at="$2" tree="$3" files="$4" listing="$5" f
  shift 5
  f=$(stamp_file "$root") || return 1
  mkdir -p "${f%/*}" 2>/dev/null || return 1
  if ! cp "$listing" "${f%.json}.list.$$" 2>/dev/null || ! mv -f "${f%.json}.list.$$" "${f%.json}.list"; then
    rm -f "${f%.json}.list.$$"
    return 1
  fi
  # The file list goes through a file, not argv: one argument is capped
  # (128 KiB on Linux, E2BIG).
  printf '%s' "$files" > "$f.files.$$" 2>/dev/null || return 1
  if ! jq -nc --arg r "$root" --argjson at "$at" --arg t "$tree" --arg b "${MYSPEC_BASE_REF:-}" \
      --rawfile f "$f.files.$$" '{root: $r, at: $at, tree: $t, base: $b,
        files: ($f | split("\n") | map(select(. != ""))), checks: $ARGS.positional}' \
      --args "$@" > "$f.$$" 2>/dev/null || ! mv -f "$f.$$" "$f"; then
    rm -f "$f.$$" "$f.files.$$"
    return 1
  fi
  rm -f "$f.files.$$"
}

# stamp_changed <root> <old key> <new listing> -> STAMP_CHANGED, the paths
# that differ between the stamped tree and the one <new listing> describes,
# and STAMP_GITLINK, 1 when one of them is a gitlink in either.
# Fails when the stamp's listing is gone or no longer matches its key (a
# concurrent rewrite): no comparison, no reuse.
stamp_changed() {
  local f links
  STAMP_CHANGED="" STAMP_GITLINK=0
  f=$(stamp_file "$1") || return 1
  [ "$(git hash-object --stdin < "${f%.json}.list" 2>/dev/null || printf '')" = "$2" ] || return 1
  STAMP_CHANGED=$(stamp_list_diff "${f%.json}.list" "$3") || return 1
  # A gitlink (a submodule, a nested clone) that moved, came or went: its
  # path names no file a `paths` glob such as sub/** matches, so no check
  # is reused across it (STAMP_GITLINK).
  links=$(cat "${f%.json}.list" "$3" | tr '\0' '\n' | LC_ALL=C awk 'sub(/^160000 [0-9a-f]+ [0-9]+\t/, "")' | LC_ALL=C sort -u) || return 1
  if [ -n "$links" ] && [ -n "$(LC_ALL=C comm -12 <(printf '%s\n' "$STAMP_CHANGED" | LC_ALL=C sort -u) <(printf '%s\n' "$links"))" ]; then
    STAMP_GITLINK=1
  fi
  return 0
}

# stamp_check_reusable <check json> <changed paths> <aidir only> -> 0 when a
# check that passed on the stamped tree still holds after these changes: one
# with a usable `paths` when no changed path matches it (R11's rule, an
# ${aiDir}/ doc included), one without `paths` only when every change is
# under ${aiDir}/ (<aidir only> 1). An unusable `paths` never holds.
stamp_check_reusable() {
  local state glob re alt="" f globs=""
  if stamp_node; then
    # The state, then the globs, one per line ("." keeps a trailing empty one).
    globs=$(printf '%s' "$1" | node "$HOOK_LIB/json-read.mjs" paths 2>/dev/null && printf .) || return 1
    globs=${globs%.}
    state=${globs%%$'\n'*}
    globs=${globs#*$'\n'}
  else
    state=$(printf '%s' "$1" | jq -r '.paths
      | if . == null then "absent"
        elif type == "array" and length > 0 and all(.[]; type == "string") then "list"
        else "bad" end' 2>/dev/null) || return 1
  fi
  case "$state" in
    absent) [ "$3" = 1 ]; return ;;
    list) ;;
    *) return 1 ;;
  esac
  while IFS= read -r glob; do
    re=$(glob_regex "$glob") || return 1
    alt="${alt:+$alt|}$re"
  done < <(if stamp_node; then printf '%s' "$globs"; else printf '%s' "$1" | jq -r '.paths[]'; fi)
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    [[ "$f" =~ $alt ]] && return 1
  done <<< "$2"
  return 0
}

# stamp_required_ids <config file> -> STAMP_IDS, one id per required check of
# the checkout's verification.json, and STAMP_CHECKS, the checks themselves
# (one JSON per line, in the same order), through the settings reader the
# gate uses. STAMP_CHECK_COUNT is how many, and STAMP_CHECKS_JSON and
# STAMP_CONTAINERS_JSON the settings as read (order_checks in run.sh compares
# them). Fails when the reader fails: the caller runs the checks, which
# reports it.
stamp_required_ids() {
  local root checks
  root=$(dirname "$(dirname "$1")")
  read_setting verification.checks "$root" || return 1
  checks=$SETTING
  read_setting verification.containers "$root" || return 1
  CONTAINERS_JSON=$SETTING
  STAMP_CHECKS_JSON=$checks STAMP_CONTAINERS_JSON=$CONTAINERS_JSON
  STAMP_IDS="" STAMP_CHECKS="" STAMP_CHECK_COUNT=0
  while IFS= read -r check; do
    [ -n "$check" ] || continue
    STAMP_IDS+="$(stamp_check_id "$check")"$'\n'
    STAMP_CHECKS+="$check"$'\n'
    STAMP_CHECK_COUNT=$((STAMP_CHECK_COUNT + 1))
  # Required as run_checks and verify-suite read it: `jq -r .required`
  # printing true, so the string "true" counts too.
  done < <(if stamp_node; then
      printf '%s' "$checks" | node "$HOOK_LIB/json-read.mjs" required-checks 2>/dev/null
    else
      printf '%s' "$checks" | jq -c 'if type == "array" then .[] | select((.required | tostring) == "true") else empty end'
    fi)
}

# stamp_covers' reads, jq or node (stamp_node). stamp_at -> the start of the
# run STAMP_JSON records, floored. stamp_facts_files <facts file> -> the
# session's code files (session_stamp_facts). stamp_facts_late <facts file>
# <at> -> the paths of its writes at or after <at>; fails when they cannot be
# read. stamp_tree_for <root> <facts file> <ids file> <kept file> -> the
# stamp's tree when it names <root> and MYSPEC_BASE_REF, starts after the
# session's last code write, and holds every id and every kept file (one per
# line in those files); nothing otherwise.
stamp_at() {
  if stamp_node; then
    printf '%s' "$STAMP_JSON" | node "$HOOK_LIB/json-read.mjs" stamp-at 2>/dev/null || true
  else
    printf '%s' "$STAMP_JSON" | jq -r '.at | floor'
  fi
}
stamp_facts_files() {
  if stamp_node; then
    node "$HOOK_LIB/json-read.mjs" facts-files "$1" 2>/dev/null
  else
    jq -r '.files[]' "$1"
  fi
}
stamp_facts_late() {
  if stamp_node; then
    [ -n "$2" ] && node "$HOOK_LIB/json-read.mjs" facts-late "$1" "$2" 2>/dev/null
  else
    jq -r --argjson at "$2" '.writes[] | select(.at >= $at) | .path' "$1" 2>/dev/null
  fi
}
stamp_tree_for() {
  if stamp_node; then
    printf '%s' "$STAMP_JSON" | node "$HOOK_LIB/json-read.mjs" stamp-tree "$1" "${MYSPEC_BASE_REF:-}" "$3" "$4" "$2" 2>/dev/null
  else
    printf '%s' "$STAMP_JSON" | jq -r --arg r "$1" --arg b "${MYSPEC_BASE_REF:-}" \
      --rawfile ids "$3" --rawfile kept "$4" --slurpfile s "$2" '
      select(.root == $r and .base == $b and ($s[0].last < .at)
        and (($ids | split("\n") | map(select(. != ""))) - .checks | length) == 0
        and (($kept | split("\n") | map(select(. != ""))) - .files | length) == 0) | .tree' 2>/dev/null
  fi
}

# stamp_drop_landed <kept file> -> takes out of that list (one path per line)
# every file whose content is the merge base's, when the base is on the
# remote default branch (BASE_REMOTE_REF): part one of the work landed there
# and the branch merged it back, so verify-suite no longer lists the file
# (#936). Being there is enough, however it got there (a merged PR, a direct
# push): what is upstream is no longer this session's to block on. With a
# local default branch nothing is taken out: a commit straight to it is still
# only this machine's. Fails, with the list as it was, when a command fails,
# or when nothing would be left: then the run's own list may have been empty,
# and a per-file check passed over nothing. Git looks only at the listed
# paths, through xargs (E2BIG), so the cost does not grow with the checkout.
stamp_drop_landed() {
  local rc=1 remote
  [ -n "${BASE_REMOTE_REF:-}" ] && [ -n "${MYSPEC_BASE_REF:-}" ] || return 1
  # The base came from a name git may resolve to a local branch or tag.
  remote=$(git -C "$REPO_ROOT" merge-base HEAD "$BASE_REMOTE_REF" 2>/dev/null) || return 1
  [ "$remote" = "$MYSPEC_BASE_REF" ] || return 1
  if LC_ALL=C sort -u "$1" > "$1.all" \
      && tr '\n' '\0' < "$1.all" | xargs -0 git -C "$REPO_ROOT" ls-tree -r --name-only -z "$MYSPEC_BASE_REF" -- 2>/dev/null \
        | tr '\0' '\n' | LC_ALL=C sort -u > "$1.base" \
      && tr '\n' '\0' < "$1.all" | xargs -0 git -C "$REPO_ROOT" --literal-pathspecs diff --name-only -z --no-renames "$MYSPEC_BASE_REF" -- 2>/dev/null \
        | tr '\0' '\n' | LC_ALL=C sort -u > "$1.diff" \
      && LC_ALL=C comm -23 "$1.base" "$1.diff" > "$1.same" \
      && LC_ALL=C comm -23 "$1.all" "$1.same" > "$1.left" \
      && [ -s "$1.left" ] && mv -f "$1.left" "$1"; then
    rc=0
  fi
  rm -f "$1.all" "$1.base" "$1.diff" "$1.same" "$1.left"
  return "$rc"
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
# - every code file the session wrote there that still exists was among the
#   files the checks saw (MYSPEC_SESSION_FILES), so a per-file check did not
#   pass over an empty list (a deleted or renamed-away file is in no list;
#   the tree compare covers its removal). A file whose content is the merge
#   base's is not asked for when that base is on the remote default branch:
#   it landed upstream, so it left the list (stamp_drop_landed, #936);
# - no write of this session of any kind there dated at or after its start
#   is outside ${aiDir}/ or a code file: a git-ignored file (.env.test) is
#   in no tree key, yet the checks may read it;
# - the working tree's key is the stamp's, or every path that differs is
#   under the checkout's ${aiDir}/ (feature docs, plans, logs) and matches
#   the `paths` of no required check (stamp_check_reusable). Any other
#   difference runs the checks, whoever made it and whether or not it counts
#   as code: a package.json, a lockfile, a fixture, a merge, a pull.
#   The session's own ${aiDir}/ writes at or after the start count as
#   changed too, on the same key as well: one git ignores is in no key.
# When all of that holds but for some checks whose `paths` match the
# ${aiDir}/ change, it returns 1 with STAMP_REUSED set: the places, counted
# from 0 among the required checks, of those the stamp still stands for
# (" 1 2 "), and STAMP_TREE, the tree's key now. run_checks runs the rest,
# as lib/verify-suite.sh does, and these only when the rest changed the tree
# (stamp_tree_unchanged). STAMP_REUSED is empty in every other case.
# Fails closed: a session file it cannot read, or a tree it cannot key,
# runs the checks. Inside the stop's budget (R13): with less than
# STAMP_BUDGET_FLOOR seconds left it is not tried, and the tree key, the
# step that grows with the checkout, runs under run_with_cap with half the
# time left, so the checks keep the rest when it runs out. Sets STAMP_NOTE
# for the stop message.
STAMP_BUDGET_FLOOR=20
stamp_covers() {
  local at tree cur lst check rc=0 f tmp late remaining place=0 rerun=0 reused=" "
  STAMP_NOTE="" STAMP_REUSED="" STAMP_TREE="" STAMP_CHANGED=""
  remaining=$(gate_remaining)
  [ "$remaining" -ge "$STAMP_BUDGET_FLOOR" ] || return 1
  stamp_read "$REPO_ROOT"
  [ -n "$STAMP_JSON" ] || return 1
  stamp_required_ids "$1" || return 1
  [ -n "$STAMP_IDS" ] || return 1
  at=$(stamp_at)
  stamp_session_facts || return 1
  # The lists go to jq (or node) through files, not argv (E2BIG): <tmp>.facts,
  # the session's facts; <tmp>.kept, its code files that still exist (one it
  # deleted or renamed away is in no exported list, verify-suite leaves
  # deleted files out, and the tree compare below covers its removal);
  # <tmp>.ids, the required checks.
  tmp=$(mktemp "${TMPDIR:-/tmp}/.myspec-covers.XXXXXX") || return 1
  printf '%s' "$STAMP_FACTS" > "$tmp.facts"
  printf '%s' "$STAMP_IDS" > "$tmp.ids"
  : > "$tmp.kept"
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    if [ -e "$REPO_ROOT/$f" ] || [ -L "$REPO_ROOT/$f" ]; then
      printf '%s\n' "$f" >> "$tmp.kept"
    fi
  done < <(stamp_facts_files "$tmp.facts")
  # The session's writes of any kind at or after the run's start ("/", which
  # no aiDir holds, when they cannot be read).
  late=$(stamp_facts_late "$tmp.facts" "$at") || late=/
  tree=$(stamp_tree_for "$REPO_ROOT" "$tmp.facts" "$tmp.ids" "$tmp.kept") || tree=""
  # Refused: ask what landed only when the file list is the one thing in the
  # way (with no file to hold, $tmp being empty, the stamp would do).
  if [ -z "$tree" ] && [ -n "$(stamp_tree_for "$REPO_ROOT" "$tmp.facts" "$tmp.ids" "$tmp")" ] \
      && stamp_drop_landed "$tmp.kept"; then
    tree=$(stamp_tree_for "$REPO_ROOT" "$tmp.facts" "$tmp.ids" "$tmp.kept") || tree=""
  fi
  rm -f "$tmp" "$tmp.facts" "$tmp.ids" "$tmp.kept"
  [ -n "$tree" ] || return 1
  stamp_aidir_only "$REPO_ROOT" "$late" || return 1
  lst=$(mktemp "${TMPDIR:-/tmp}/.myspec-stamp-list.XXXXXX") || return 1
  if ! cur=$(stamp_key_capped "$lst" $(( remaining / 2 ))) || [ -z "$cur" ]; then
    rc=1
  elif [ "$cur" != "$tree" ]; then
    if ! stamp_changed "$REPO_ROOT" "$tree" "$lst" || [ "$STAMP_GITLINK" -eq 1 ] \
        || ! stamp_aidir_only "$REPO_ROOT" "$STAMP_CHANGED"; then
      rc=1
    fi
  fi
  rm -f "$lst" "${CAP_SENTINEL:-}"
  [ "$rc" -eq 0 ] || return 1
  while IFS= read -r check; do
    [ -n "$check" ] || continue
    if stamp_check_reusable "$check" "$STAMP_CHANGED"$'\n'"$late" 1; then
      reused+="$place "
    else
      rerun=1
    fi
    place=$((place + 1))
  done <<< "$STAMP_CHECKS"
  if [ "$rerun" -eq 1 ]; then
    [ "$reused" = " " ] || STAMP_REUSED=$reused STAMP_TREE=$cur
    return 1
  fi
  STAMP_NOTE="Suite reused$ROOT_LABEL: every required check passed in a lib/verify-suite.sh run started at $(stamp_time "$at") on this tree (or one that differs only under $(ai_dir "$REPO_ROOT" 2>/dev/null)/), after this session's last code write there, so the checks did not run again."
}

# stamp_key_capped <listing file> <seconds> -> stamp_tree_key of REPO_ROOT
# under that cap. The caller removes CAP_SENTINEL.
stamp_key_capped() {
  export -f stamp_tree_key
  run_with_cap "$2" "stamp_tree_key $(printf '%q' "$REPO_ROOT") $(printf '%q' "$1")"
}

# stamp_tree_unchanged -> 0 when the tree still has the key stamp_covers left
# in STAMP_TREE. Fails when it differs, cannot be keyed or no time is left:
# the reused checks then run, or are named as not run (R13).
stamp_tree_unchanged() {
  local lst cur remaining
  remaining=$(( $(gate_remaining) / 2 ))
  [ "$remaining" -gt 0 ] || return 1
  lst=$(mktemp "${TMPDIR:-/tmp}/.myspec-stamp-list.XXXXXX") || return 1
  cur=$(stamp_key_capped "$lst" "$remaining") || cur=""
  rm -f "$lst" "${CAP_SENTINEL:-}"
  [ -n "$cur" ] && [ "$cur" = "$STAMP_TREE" ]
}

# stamp_session_facts -> STAMP_FACTS, the session's writes in the checkout
# REPO_ROOT (and in checkouts of other repositories nested in it) as
# {last, files, writes}: the latest code write's time (1e18 for one with no
# time, so it is never before a run), the code files, repo-relative, and
# every write of any kind as {path, at} (at 1e18 when missing). Fails
# when the session file gives no answer: the hook asks only for an armed
# checkout, so it has a write.
stamp_session_facts() {
  local root nested=() tmp
  STAMP_FACTS=""
  # The checkouts under this one that are another repository's.
  while IFS= read -r root; do
    [ -n "$root" ] || continue
    same_repo "$root" || nested+=("$root")
  done < <(session_write_roots_under "$STATE_HOME" "$SESSION_ID" "$REPO_ROOT")
  # One pass over the session's writes in scope: the latest code write and
  # the code files, as repo-relative paths. The nested roots go through a
  # file, not argv (E2BIG).
  tmp=$(mktemp "${TMPDIR:-/tmp}/.myspec-nested.XXXXXX") || return 1
  [ "${#nested[@]}" -eq 0 ] || printf '%s\n' "${nested[@]}" > "$tmp"
  STAMP_FACTS=$(session_stamp_facts "$STATE_HOME" "$SESSION_ID" "$REPO_ROOT" "$tmp")
  rm -f "$tmp"
  [ -n "$STAMP_FACTS" ]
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
# ($$, the same in a command substitution) and prints its directory. It
# claims the lock as run.sh checkout_lock does: the claim is the pid file,
# created with noclobber (claim_file, O_EXCL), not the mkdir, which uutils
# coreutils (Ubuntu 26.04) reports as a success to several processes at
# once. Only a lock whose pid file names a dead process is taken over: an
# empty or missing pid file is a holder that made the directory and has not
# written its pid yet, unless the directory is more than 10 s old (a holder
# that died before writing it). The takeover is suite_takeover's, so two
# waiters never both remove it.

# suite_lock_stale <dir> -> 0 when the lock at <dir> may be taken over: its
# pid file names a dead process, or it has none and is more than 10 s old
# (lock_older_than_10s, which does not count a path gone mid-check as old).
suite_lock_stale() {
  local pid
  [ -d "$1" ] || return 1
  pid=$(cat "$1/pid" 2>/dev/null || printf '')
  if [ -n "$pid" ]; then
    # Read it again: the holder may have released the lock and exited since,
    # and another process taken it (#959).
    ! kill -0 "$pid" 2>/dev/null && [ "$(cat "$1/pid" 2>/dev/null)" = "$pid" ]
  else
    lock_older_than_10s "$1"
  fi
}

# suite_takeover <dir> -> removes a stale lock under a mutex (<dir>.takeover,
# a file claimed as the pid file is), deciding again under it that the lock
# is stale. Two waiters can read the same dead pid; without the mutex the
# second would remove the lock the first had just taken. A mutex left by a
# waiter that died holding it is removed once older than 10 s, with -r for
# the directory an older version made.
suite_takeover() {
  local mx="$1.takeover"
  if ! claim_file "$mx" "$$"; then
    if lock_older_than_10s "$mx"; then
      rm -rf "$mx"
    fi
    sleep 1
    return 0
  fi
  if suite_lock_stale "$1"; then
    rm -rf "$1"
  fi
  rm -f "$mx"
}

suite_lock() {
  local dir said=0 gone=0 unheld=0
  dir=$(lock_dir_for "$1" suite) || return 1
  mkdir -p "${dir%/*}" 2>/dev/null || return 1
  until mkdir "$dir" 2>/dev/null && claim_file "$dir/pid" "$$"; do
    # The claim failed with no lock there: the locks directory itself is gone
    # or unwritable. Retry a few times (a holder releasing it), then fail.
    if [ ! -d "$dir" ]; then
      gone=$((gone + 1))
      [ "$gone" -lt 5 ] || return 1
      mkdir -p "${dir%/*}" 2>/dev/null || true
      continue
    fi
    # A lock no running process holds is a holder still starting, a dead
    # one's, or this run's own whose pid could not be written (a full or
    # read-only disk). Give up once that has lasted past the 10 s takeover
    # grace. Count before the takeover: on a full disk it cannot claim its
    # mutex either, and would be tried again for good (#970).
    if live_holder "$dir"; then
      unheld=0
    else
      unheld=$((unheld + 1))
      [ "$unheld" -le 15 ] || return 1
    fi
    if suite_lock_stale "$dir"; then
      suite_takeover "$dir"
      continue
    fi
    [ "$said" -eq 1 ] || echo "verify-suite: another verify-suite run holds $1; waiting for it" >&2
    said=1
    sleep 1
  done
  # Whose run it is, for suite_own_background. A takeover removed the dead
  # holder's with its directory.
  [ -z "${CLAUDE_CODE_SESSION_ID:-}" ] || printf '%s\n' "$CLAUDE_CODE_SESSION_ID" 2>/dev/null > "$dir/session" || true
  printf '%s\n' "$dir"
}

# suite_running <root> -> 0 while a live verify-suite run holds the checkout.
suite_running() {
  local dir
  dir=$(lock_dir_for "$1" suite) || return 1
  live_holder "$dir"
}

# suite_own_background <root> <session id> <commands> -> 0 when the live run
# in <root> is this session's own background task, so Claude Code starts a new
# turn when it ends (#950). Needs both: the lock names the session, and one of
# its running background shell tasks (<commands>, from the Stop payload's
# background_tasks) has verify-suite.sh as a word, or verify:suite, the name
# for a project's script that wraps it (#972). The lock alone would let a
# detached run pass, which wakes nobody; so does a command with a lone `&`,
# refused in any of the tasks. The match reads text, not shell: a task that
# only names the script (`tail -f verify-suite.sh`) beside a detached run
# still passes, with the checkout armed. Only in an attended session: an
# unattended one (claude -p, CI) stops a background command at a time limit,
# and its caller may take the turn's end as the result. A background
# subagent's own background suite passes too: it has the same session id and
# is in the payload, and the subagent's end starts the new turn (a suite that
# outlives its subagent resumes it). One in a subagent's foreground is not in
# the payload, so it blocks.
suite_own_background() {
  local dir cmds="$3" re='(^|[/[:space:]"'\''])(verify-suite\.sh|verify:suite)($|[[:space:]"'\'';|)])'
  [ "${CLAUDE_CODE_SESSION_ATTENDED:-}" = 1 ] && [ -n "$2" ] || return 1
  [[ "$cmds" =~ $re ]] || return 1
  # What is left of `&` after `&&`, `>&` (2>&1) and `&>` detaches a command.
  cmds=${cmds//&&/}; cmds=${cmds//>&/}; cmds=${cmds//&>/}
  [[ "$cmds" != *"&"* ]] || return 1
  dir=$(lock_dir_for "$1" suite) || return 1
  [ "$(cat "$dir/session" 2>/dev/null)" = "$2" ]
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
