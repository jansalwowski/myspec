#!/usr/bin/env bash
# session-event.sh
# The session-state file: one append-only JSONL file per session,
# .claude/state/sessions/<session_id>.jsonl in the main checkout, beside the
# session's live log (<session_id>.md); myspec-state/sessions/ in the git
# common dir for a repository with no main checkout (session_home,
# session_dir). The only writer and reader of it.
# Sourced by the hooks (after lib/hook-core.sh), run by skills and libs.
#
# One event per line, each with "at" (epoch seconds), added on append:
#   {"t":"write","root":<checkout>,"rel":<repo-relative path>,"kind":"code|file","via":"bash|tool","blob":<id>,"agent":<agent_id>}
#       mark-code-changed.sh, per written file; "agent" only from a subagent;
#       "blob" (the file after the write) only for a Bash write to a file the
#       content checks cover
#   {"t":"pre","root":<checkout>,"rel":<repo-relative path>,"blob":<id or "">}
#       mark-code-changed.sh at PreToolUse, the file before a Bash write
#   {"t":"verified","root":<checkout>,"agent":<agent_id>}
#       verify-before-stop.sh, per checkout it ran the checks in; "agent" only
#       from a subagent's gate, which disarms only that subagent's writes (R16)
#   {"t":"agent-stop","agent":<agent_id>}
#       verify-before-stop.sh at SubagentStop, when that subagent's gate lets
#       it stop (R16); without "agent" (a SubagentStop payload with no
#       agent_id) every subagent counts as stopped
#   {"t":"checked","root":<checkout>,"rel":<repo-relative path>,"blob":<id>,"pairs":<n>,"sig":<text>}
#       verify-before-stop.sh (stop-gate/content.sh), per file whose content
#       checks passed: "blob" the id of the bytes judged, "pairs" how many
#       Bash-write pairs of the file were judged with them, "sig" the rules
#       and aiDir it was judged under. The next Stop skips the file only
#       while all three still hold
#   {"t":"isolation","mode":"develop|worktree|","path":<worktree>,"note":<text>}
#       set-isolation.sh; an empty mode is a --reset
#   {"t":"implement","state":"start|stop"}
#       mark-code-changed.sh, when a Bash command runs `session-event.sh
#       implement start|stop` (the model never sees its session id; the
#       hook's payload carries it)
#   {"t":"visibility","repo":<host/owner/repo>,"value":"public|private|internal"}
#       guard-public-posts.sh, the visibility gh reported for a repository a
#       post went to, so a session asks once per repository
#   {"t":"notice","what":<key>}
#       a one-time step was taken: "guard-settings" (guard-worktree-context.sh
#       denied once because the settings reader failed)
#
# Subagents share their parent's session_id (#225), so a subagent's events
# land in, and its reads come from, the parent's file. There is no
# cross-session lookup: a decision is never inherited from another session.
#
# Appends are one `printf '%s\n'` of one short line to a file opened with
# O_APPEND (`>>`), so concurrent subagents' lines do not interleave. Readers
# skip a line that does not parse (a truncated last line).
#
# Usage (run):
#   session-event.sh [--root <dir>] append <session_id> <json object>
#   session-event.sh [--root <dir>] events <session_id>
#   session-event.sh implement start|stop
#   session-event.sh [--root <dir>] dir
# --root names a directory in the checkout (default: the cwd's); the file
# lives in that checkout's main checkout. `implement` prints a note and
# records nothing itself: mark-code-changed.sh records it with the session id.
# `dir` prints the directory holding the sessions' files, live logs included
# (session_dir of session_home), so a skill run from a linked worktree lists
# the main checkout's logs; it needs no jq.
#
# bash 3.2 compatible (macOS /bin/bash).
# SC2034: the globals (ISO_*) are read by the sourcing scripts. SC2016: the
# single-quoted programs are jq, whose $names are jq variables.
# shellcheck disable=SC2034,SC2016

if ! declare -F checkout_facts >/dev/null 2>&1; then
  # shellcheck source=lib/hook-core.sh
  . "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/hook-core.sh"
fi

# The 2.x state this file replaced — the /tmp write ledger, the isolation
# marker, the implement marker — is not read: 3.0 ships without the one-
# release import shim (#266), and update tells the user to finish open
# sessions first.

# jq: the events of a file, read with -R. A line that is not a JSON object
# (a truncated last line, garbage) is skipped.
SESSION_EVENTS_JQ='inputs | try fromjson catch empty | select(type == "object" and (.t | type) == "string")'

# session_home <path> -> where the session file for <path> lives: the main
# checkout of the checkout holding it (CF_MAIN), after climbing out of any
# submodule into its superproject, so a submodule write is filed with the
# checkout that verifies it. A repository with no main checkout git can name
# from every worktree (a bare clone with worktrees, a --separate-git-dir
# checkout) gets its common dir instead, so all its worktrees share one file
# (session_dir). Without git, the nearest directory holding a .myspec.json.
session_home() {
  local dir
  if outer_checkout_facts "$1"; then
    if [ -n "$CF_MAIN" ] && [ "$CF_COMMON_DIR" = "$CF_MAIN/.git" ]; then
      printf '%s\n' "$CF_MAIN"
    else
      printf '%s\n' "$CF_COMMON_DIR"
    fi
    return 0
  fi
  dir=$(existing_dir "$1") || return 1
  dir=$(physical_dir "$dir") || return 1
  while :; do
    if [ -f "$dir/.myspec.json" ]; then
      printf '%s\n' "$dir"
      return 0
    fi
    [ "$dir" != "/" ] || return 1
    dir=$(dirname "$dir")
  done
}

# session_tracked <home> -> 0 when the checkout uses the state file: a myspec
# project or one with a stop gate. A write in an unrelated repository leaves
# no state tree there.
session_tracked() {
  [ -f "$1/.myspec.json" ] || [ -f "$1/.claude/verification.json" ]
}

# session_tracked_at <home> <checkout> -> 0 when the session home or the
# checkout written to is tracked: a linked worktree's branch can add the stop
# gate, or .myspec.json, that its main checkout does not have yet. The
# events still go to <home>.
session_tracked_at() {
  session_tracked "$1" || { [ -n "${2:-}" ] && session_tracked "$2"; }
}

# session_dir <home> -> the directory holding the session files of <home>:
# .claude/state/sessions/ in a checkout, myspec-state/sessions/ in a git
# common dir (session_home). A checkout passed directly whose repository
# files under its common dir (a --separate-git-dir main checkout) maps there
# too, so a reader given the checkout finds the writers' file.
session_dir() {
  if [ -f "$1/HEAD" ] && [ -d "$1/objects" ] && [ ! -e "$1/.git" ]; then
    printf '%s/myspec-state/sessions\n' "$1"
    return 0
  fi
  if [ -e "$1/.git" ] && [ ! -d "$1/.git" ] && checkout_facts "$1" && [ "$CF_ROOT" = "$1" ] \
      && [ "$CF_SUBMODULE" = 0 ] && [ "$CF_LINKED" = 0 ] && [ "$CF_COMMON_DIR" != "$1/.git" ]; then
    printf '%s/myspec-state/sessions\n' "$CF_COMMON_DIR"
    return 0
  fi
  printf '%s/.claude/state/sessions\n' "$1"
}

# session_file <home> <session id> -> the file's path. Fails on an id that
# cannot be a file name.
session_file() {
  local dir
  case "$2" in
    ''|.*|*[!A-Za-z0-9._:-]*) return 1 ;;
  esac
  dir=$(session_dir "$1")
  printf '%s/%s.jsonl\n' "$dir" "$2"
}

# session_keep <home> <session id> <root> <rel> -> "kept:<id>": copies the
# file as it is now to <session file without .jsonl>.blobs/<id>, <id> being
# the blob id of its bytes (computed, not written to the object store). The
# Bash-write snapshot when the object store is read-only (mark-code-changed.sh
# snapshot_blob); session-clean removes the directory with the file. Fails
# when the copy cannot be written.
session_keep() {
  local f dir id
  f=$(session_file "$1" "$2") || return 1
  dir="${f%.jsonl}.blobs"
  id=$(git -C "$3" hash-object --no-filters -- "$4" 2>/dev/null) || return 1
  case "$id" in ''|*[!0-9a-f]*) return 1 ;; esac
  if [ ! -f "$dir/$id" ]; then
    mkdir -p "$dir" 2>/dev/null || return 1
    if ! { cp -- "$3/$4" "$dir/$id.$$" 2>/dev/null && mv -f -- "$dir/$id.$$" "$dir/$id"; }; then
      rm -f -- "$dir/$id.$$"
      return 1
    fi
  fi
  printf 'kept:%s\n' "$id"
}

# session_kept <home> <session id> <id> -> the path of the copy session_keep
# made; fails when <id> is not one or the copy is gone.
session_kept() {
  local f
  case "$3" in ''|*[!0-9a-f]*) return 1 ;; esac
  f=$(session_file "$1" "$2") || return 1
  [ -f "${f%.jsonl}.blobs/$3" ] || return 1
  printf '%s\n' "${f%.jsonl}.blobs/$3"
}

# _session_write <file> <line>: appends one line, starting on a fresh line
# when the file ends in a truncated one (a writer killed mid-write), which
# would otherwise swallow this line too. Every append goes through it.
_session_write() {
  local line="$2"
  [ -d "${1%/*}" ] || mkdir -p "${1%/*}" 2>/dev/null || return 1
  if [ -s "$1" ] && [ -n "$(tail -c 1 "$1")" ]; then
    line=$'\n'"$line"
  fi
  printf '%s\n' "$line" >> "$1"
}

# session_append <home> <session id> <json object>: appends the object with
# "at" set to now, as one line. Fails on anything but an object with a
# string "t".
session_append() {
  local f line
  f=$(session_file "$1" "$2") || return 1
  line=$(printf '%s' "$3" | jq -c --argjson at "$(date +%s)" \
    'if type == "object" and (.t | type) == "string" then . + {at: $at} else error("not an event") end' 2>/dev/null) || return 1
  case "$line" in *$'\n'*) return 1 ;; esac
  _session_write "$f" "$line"
}

# session_append_many <home> <session id>: session_append for each JSON value
# on stdin, all with the same "at", from one jq call: a hook recording many
# events at once (mark-code-changed.sh, a Bash command writing many files)
# pays for one process, not one per event (#277). A value that is not an
# object with a string "t" is dropped. Each line is still its own append.
session_append_many() {
  local f line first=1
  f=$(session_file "$1" "$2") || return 1
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    if [ "$first" = 1 ]; then
      _session_write "$f" "$line" || return 1
      first=0
    else
      printf '%s\n' "$line" >> "$f" || return 1
    fi
  done < <(jq -c --argjson at "$(date +%s)" \
    'select(type == "object" and (.t | type) == "string") | . + {at: $at}' 2>/dev/null)
}

# session_query <home> <session id> <jq program over $ev, the event array>
# [jq args...] -> the program's raw output; nothing when the file is absent.
session_query() {
  local f prog="$3"
  f=$(session_file "$1" "$2") || return 0
  [ -f "$f" ] || return 0
  shift 3
  jq -r -R -n "$@" "[$SESSION_EVENTS_JQ] as \$ev | $prog" "$f" 2>/dev/null || true
}

# session_events <home> <session id> -> the parsed events, one per line.
session_events() {
  session_query "$1" "$2" '$ev[] | tojson'
}

# session_armed_roots <home> <session id> [scope] -> each checkout with a code
# write after its last verified event, in first-written order. <scope> says
# which writes arm it (R16):
#   (empty)      any write
#   main         a write of the main session (no "agent"), or of a subagent
#                that has stopped since its last write there: its own gate
#                has had its turn, so what it left armed is the parent's
#   agent:<id>   a write of that subagent
#   own          a write of the main session only (R6: a checkout no
#                subagent alone armed)
# A `verified` event with an "agent" (a subagent's gate) disarms only that
# subagent's writes in the checkout; one without disarms them all. A write of
# a subagent after its `agent-stop` (resumed through SendMessage) makes it a
# running subagent again. An `agent-stop` without "agent" stops every
# subagent. With <idle> (seconds, main scope): a subagent whose last write is
# that old counts as stopped too, so one that ended without its SubagentStop
# hook running (interrupted, killed) does not leave its writes unverified.
session_armed_roots() {
  session_query "$1" "$2" '
    reduce $ev[] as $e ({order: [], roots: {}, stopped: {}, last: {}};
      (($e.agent // "") | if type == "string" then . else "" end) as $a
      | if $e.t == "agent-stop" then
        (if $a != "" then .stopped[$a] = true else .stopped |= map_values(true) end)
      elif ($e.root | type) != "string" then .
      elif $e.t == "verified" then
        (if $a == "" then .roots[$e.root] = {main: false, agents: {}}
         else del(.roots[$e.root].agents[$a]) end)
      elif $e.t == "write" and $e.kind == "code" then
        (if .roots | has($e.root) then . else .order += [$e.root] | .roots[$e.root] = {main: false, agents: {}} end)
        | if $a == "" then .roots[$e.root].main = true
          else .roots[$e.root].agents[$a] = true | .stopped[$a] = false
            | .last[$a] = (if ($e.at | type) == "number" then $e.at else 0 end) end
      else . end)
    | . as $s
    | $s.order[]
    | . as $r
    | $s.roots[$r] as $st
    | select(
        if $scope == "" then $st.main or ($st.agents | length > 0)
        elif $scope == "own" then $st.main
        elif $scope == "main" then $st.main or any($st.agents | keys[];
          ($s.stopped[.] // false) or ($idle > 0 and now - ($s.last[.] // 0) >= $idle))
        else $st.agents[$scope | ltrimstr("agent:")] // false end)' --arg scope "${3:-}" --argjson idle "${4:-0}"
}

# jq: the session's write events, from $ev: a `write` with a string root and
# rel. Every query over the files a session wrote starts from it.
SESSION_WRITES_JQ='$ev[] | select(.t == "write" and (.root | type) == "string" and (.rel | type) == "string")'

# session_written <home> <session id> [root] [agent] -> the files the session
# wrote, code or not, sorted and unique. With <root>: the repo-relative paths
# in <root>, those in a checkout nested inside it (a submodule) included.
# Without: every file, as `<root>\t<rel>` lines. With <agent>: only that
# subagent's writes (R16).
session_written() {
  session_query "$1" "$2" "$SESSION_WRITES_JQ"'
    | select($ag == "" or (.agent // "") == $ag)
    | if $r == "" then .root + "\t" + .rel
      elif .root == $r then .rel
      elif (.root | startswith($r + "/")) then .root[($r | length) + 1:] + "/" + .rel
      else empty end' --arg r "${3:-}" --arg ag "${4:-}" | LC_ALL=C sort -u
}

# session_bash_writes <home> <session id> -> one `<root>\t<rel>\t<before>\t<after>`
# line per Bash write that carries an after-blob (mark-code-changed.sh), in
# order: the input of the Stop gate's content checks (lib/stop-gate/content.sh).
# <before> is the blob of the `pre` event recorded for the file since its
# last write event, "-" when that event found no file, else the after-blob
# of the session's previous Bash write to it, else "?" (unknown: no snapshot
# was taken). <after> is the write's after-blob, "-" when the write removed
# the file, or found none and left none (after-blob ""): the Stop gate reads
# from it whether the file existed before the session's first write, so a
# file removed and restored (`mv` away and back) is not created. One whose
# after-blob is "@" (judged but not hashed) is kept, and
# the Stop gate reads the file itself.
session_bash_writes() {
  session_query "$1" "$2" '
    reduce ($ev[] | select(.t == "pre" or .t == "write")
      | select((.root | type) == "string" and (.rel | type) == "string")) as $e
      ({pre: {}, last: {}, out: []};
      ($e.root + "\t" + $e.rel) as $k
      | if $e.t == "pre" then .pre[$k] = (if $e.blob == "" then "-" else ($e.blob | tostring) end)
        elif $e.via == "bash" and ($e.blob | type) == "string" then
          (if $e.blob == "" then "-" else $e.blob end) as $a
          | .out += [$k + "\t" + (.pre[$k] // .last[$k] // "?") + "\t" + $a]
          | .last[$k] = $a | del(.pre[$k])
        else del(.pre[$k]) | del(.last[$k]) end)
    | .out[]'
}

# session_content_checked <home> <session id> -> one
# `<root>\t<rel>\t<blob>\t<pairs>\t<sig>` line per file with a `checked`
# event, from its last one: what the Stop gate's content checks last passed
# (lib/stop-gate/content.sh). An event with a field of the wrong type, or a
# tab or newline in one, is dropped, so the file is judged again.
session_content_checked() {
  session_query "$1" "$2" '
    reduce ($ev[] | select(.t == "checked" and (.pairs | type) == "number"
        and ([.root, .rel, .blob, .sig] | all(type == "string" and (test("[\t\n]") | not))))) as $e ({};
      .[$e.root + "\t" + $e.rel] = $e.blob + "\t" + ($e.pairs | tostring) + "\t" + $e.sig)
    | to_entries[] | .key + "\t" + .value'
}

# session_seen <home> <session id> <kind> <root> <rel> <agent> [via] -> 0 when
# the same write is already recorded since <root>'s last verified event, and,
# for a subagent's write, since that subagent's last `agent-stop` (R16: a
# resumed subagent's first write records it as running again).
session_seen() {
  [ "$(session_query "$1" "$2" '
    reduce ($ev[] | select(.root == $r or .t == "agent-stop")) as $e (false;
      if $e.t == "verified" then false
      elif $e.t == "agent-stop" then
        (if $a != "" and (($e.agent // "") == "" or $e.agent == $a) then false else . end)
      elif $e.t == "write" and $e.rel == $p and $e.kind == $k and ($e.agent // "") == $a
        and ($e.via // "") == $v then true
      else . end)' --arg k "$3" --arg r "$4" --arg p "$5" --arg a "$6" --arg v "${7:-}")" = true ]
}

# session_seen_many <home> <session id> <JSON array of [kind, root, rel,
# agent, via]> -> the index of each entry session_seen would find, one per
# line, from one read of the file: a hook recording many writes at once
# asks once (#277).
session_seen_many() {
  session_query "$1" "$2" '
    (reduce ($ev[] | select((.root | type) == "string" or .t == "agent-stop")) as $e ({};
      if $e.t == "agent-stop" then
        ($e.agent // "") as $a
        | map_values(with_entries(select((.key | fromjson)[2] as $w
            | $w == "" or ($a != "" and $w != $a))))
      elif $e.t == "verified" then del(.[$e.root])
      elif $e.t == "write" then
        .[$e.root][[$e.kind, $e.rel, ($e.agent // ""), ($e.via // "")] | tojson] = true
      else . end)) as $s
    | $c | to_entries[]
    | select($s[.value[1]][[.value[0], .value[2], .value[3], .value[4]] | tojson] == true)
    | .key' --argjson c "$3"
}

# session_isolation <home> <session id> -> sets ISO_MODE (develop, worktree,
# or empty) and ISO_PATH from the session's last isolation event. A subagent
# reads its parent's, by the shared session id. The decision has no age
# limit: a session resumed the next day under the same id keeps its answer,
# and no other session's answer is ever read (#146, #416). Nor does a worktree
# removed after its merge end a worktree decision (#622): the session chose
# worktree mode, not that one tree. ISO_PATH is then empty and ISO_GONE_PATH
# names the tree that is gone, so a block can route the edit to a new one.
session_isolation() {
  local out mode path at
  ISO_MODE="" ISO_PATH="" ISO_GONE_PATH=""
  # \037, not a tab: IFS whitespace collapses, so an empty mode would shift
  # the fields.
  out=$(session_query "$1" "$2" '
    [$ev[] | select(.t == "isolation")] | last // empty
    | [(.mode // "" | tostring), (.path // "" | tostring), (.at // 0 | tostring)] | join("\u001f")')
  [ -n "$out" ] || return 0
  IFS=$'\037' read -r mode path at <<< "$out"
  case "$at" in ''|*[!0-9]*) return 0 ;; esac
  # Only an absolute path is checked: a relative one would be judged against
  # whatever directory the reader runs in.
  if [ "$mode" = worktree ] && [ "${path#/}" != "$path" ] && [ ! -d "$path" ]; then
    ISO_GONE_PATH="$path" path=""
  fi
  ISO_MODE="$mode" ISO_PATH="$path"
}

# isolation_from_env -> after session_isolation: a session with no recorded
# decision takes MYSPEC_ISOLATION=develop, the answer the person gave when
# they started a run that cannot ask, such as claude -p (#778). Only the
# hooks call it: set-isolation.sh must see the recorded decision alone.
isolation_from_env() {
  [ -z "$ISO_MODE" ] && [ "${MYSPEC_ISOLATION:-}" = develop ] && ISO_MODE=develop
  return 0
}

# session_claims <home> <since epoch> <path>... -> 0 when any session's event
# at or after <since> names one of the paths, or a path under one, as the
# checkout it wrote in or verified (root) or its isolation worktree (path).
# The unattended branch cleanup asks it before removing a worktree. Files
# last modified before <since> are skipped unread. A recorded path is
# compared as written and resolved (pwd -P): set-isolation.sh stores
# --worktree-path as given, which may run through a symlink (/tmp on macOS).
session_claims() {
  local home="$1" since="$2" dir f t rec w x phys
  shift 2
  dir=$(session_dir "$home")
  for f in "$dir"/*.jsonl; do
    [ -f "$f" ] || continue
    t=$(mtime_of "$f")
    [ "$t" -ge "$since" ] || continue
    # shellcheck disable=SC2016 # a jq program: $ev and $s are jq variables
    rec=$(session_query "$home" "$(basename "$f" .jsonl)" '
      [$ev[] | select((.at // 0) >= $s) | .root, .path
        | select(type == "string" and . != "")] | unique[]' --argjson s "$since")
    while IFS= read -r x; do
      [ -n "$x" ] || continue
      phys=$(cd "$x" 2>/dev/null && pwd -P) || phys=""
      for w in "$@"; do
        case "$x/" in "$w"/*) return 0 ;; esac
        [ -n "$phys" ] && case "$phys/" in "$w"/*) return 0 ;; esac
      done
    done <<< "$rec"
  done
  return 1
}

# session_implement_active <home> <session id> -> 0 while the session's last
# implement event is a start no older than HOOK_DECISION_TTL (and not dated
# in the future). An older start is a crashed run and counts for nothing.
session_implement_active() {
  local at age
  at=$(session_query "$1" "$2" '
    [$ev[] | select(.t == "implement")] | last // empty
    | select(.state == "start") | .at | numbers | floor')
  case "$at" in ''|*[!0-9]*) return 1 ;; esac
  age=$(( $(date +%s) - at ))
  [ "$age" -ge 0 ] && [ "$age" -le "$HOOK_DECISION_TTL" ]
}

# Run as a script: the CLI above.
if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  set -euo pipefail
  SE_ROOT="$PWD"
  if [ "${1:-}" = "--root" ]; then
    SE_ROOT="${2:-}"
    shift 2 || { echo "session-event: --root needs a directory" >&2; exit 1; }
  fi
  if [ "${1:-}" = dir ]; then
    SE_HOME=$(session_home "$SE_ROOT") || { echo "session-event: $SE_ROOT is in no checkout" >&2; exit 1; }
    session_dir "$SE_HOME"
    exit 0
  fi
  command -v jq >/dev/null 2>&1 || { echo "session-event: jq is required" >&2; exit 1; }
  case "${1:-}" in
    implement)
      case "${2:-}" in
        start|stop) ;;
        *) echo "usage: session-event.sh implement start|stop" >&2; exit 1 ;;
      esac
      echo "implement $2: recorded for this session by the mark-code-changed hook"
      exit 0
      ;;
    append|events)
      [ -n "${2:-}" ] || { echo "usage: session-event.sh [--root <dir>] append <session_id> <json> | events <session_id>" >&2; exit 1; }
      SE_HOME=$(session_home "$SE_ROOT") || { echo "session-event: $SE_ROOT is in no checkout" >&2; exit 1; }
      session_file "$SE_HOME" "$2" >/dev/null || { echo "session-event: bad session id '$2'" >&2; exit 1; }
      if [ "$1" = events ]; then
        session_events "$SE_HOME" "$2"
      else
        session_append "$SE_HOME" "$2" "${3:-}" || { echo "session-event: not an event: ${3:-}" >&2; exit 1; }
      fi
      ;;
    *)
      echo "usage: session-event.sh [--root <dir>] append|events <session_id> [json] | dir | implement start|stop" >&2
      exit 1
      ;;
  esac
fi
