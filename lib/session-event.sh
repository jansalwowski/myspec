#!/usr/bin/env bash
# session-event.sh
# The session-state file: one append-only file per session,
# .claude/state/sessions/<session_id>.tsv in the main checkout, beside the
# session's live log (<session_id>.md); myspec-state/sessions/ in the git
# common dir for a repository with no main checkout (session_home,
# session_dir). The only writer and reader of it.
# Sourced by the hooks (after lib/hook-core.sh), run by skills and libs.
#
# Format (#841): one event per line, tab-separated:
#   <t> TAB <at> TAB <key>=<value> TAB ... TAB .
# <t> is the event type ([a-z-]), <at> the epoch seconds of the append, then
# one key=value field per value ([a-z_] keys, split on the first "="), and
# a last field "." that marks the line complete: a line cut short by a
# writer killed mid-write has none, and readers skip it. A value escapes "\"
# as "\\", a tab as "\t" and a newline as "\n". The queries are POSIX awk
# programs (BWK awk, mawk, gawk): reading and writing need no jq.
#
# Deprecated (removed in v4.0.0, #842): <session_id>.jsonl, one JSON object
# per line with "at" added on append. A session whose .jsonl file exists
# (opened before the upgrade, or resumed after it) keeps reading and
# appending to it through jq (session_format); every reader and writer below
# answers for both formats, with the same output. When both files exist (an
# older hook appended a .jsonl to a session this version started in .tsv),
# the readers take the events of both, in order of "at", and appends go to
# the .jsonl. With no jq, a session reads and appends its .tsv alone: its
# .jsonl is not read, and a hook that runs without jq (#830) starts the
# .tsv.
#
# The events, as key=value fields:
#   write    root=<checkout> rel=<repo-relative path> kind=code|file
#            via=bash|tool blob=<id> agent=<agent_id>
#       mark-code-changed.sh, per written file; "agent" only from a subagent;
#       "blob" (the file after the write) only for a Bash write to a file the
#       content checks cover
#   pre      root=<checkout> rel=<repo-relative path> blob=<id or "">
#       mark-code-changed.sh at PreToolUse, the file before a Bash write
#   verified root=<checkout> agent=<agent_id>
#       verify-before-stop.sh, per checkout it ran the checks in; "agent" only
#       from a subagent's gate, which disarms only that subagent's writes (R16)
#   agent-stop agent=<agent_id>
#       verify-before-stop.sh at SubagentStop, when that subagent's gate lets
#       it stop (R16); without "agent" (a SubagentStop payload with no
#       agent_id) every subagent counts as stopped
#   checked  root=<checkout> rel=<repo-relative path> blob=<id> pairs=<n> sig=<text>
#       verify-before-stop.sh (stop-gate/content.sh), per file whose content
#       checks passed: "blob" the id of the bytes judged, "pairs" how many
#       Bash-write pairs of the file were judged with them, "sig" the rules
#       and aiDir it was judged under. The next Stop skips the file only
#       while all three still hold. In .jsonl, "pairs" is a JSON number
#   isolation mode=develop|worktree| path=<worktree> note=<text> prompt=<id>
#       set-isolation.sh; an empty mode is a --reset. "prompt" only on a small
#       change nobody was asked about: the decision ends with that user prompt
#   implement state=start|stop
#       mark-code-changed.sh, when a Bash command runs `session-event.sh
#       implement start|stop` (the model never sees its session id; the
#       hook's payload carries it)
#   visibility repo=<host/owner/repo> value=public|private|internal
#       guard-public-posts.sh, the visibility gh reported for a repository a
#       post went to, so a session asks once per repository
#   notice   what=<key>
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
#   session-event.sh [--root <dir>] append <session_id> <type> [key=value...]
#   session-event.sh [--root <dir>] append <session_id> <json object>   (deprecated, needs jq)
#   session-event.sh [--root <dir>] events <session_id>
#   session-event.sh implement start|stop
#   session-event.sh [--root <dir>] dir
# --root names a directory in the checkout (default: the cwd's); the file
# lives in that checkout's main checkout. `events` prints each event as one
# JSON object, in either format. `implement` prints a note and records
# nothing itself: mark-code-changed.sh records it with the session id.
# `dir` prints the directory holding the sessions' files, live logs included
# (session_dir of session_home), so a skill run from a linked worktree lists
# the main checkout's logs. Only a .jsonl session and the JSON form of
# `append` need jq.
#
# bash 3.2 compatible (macOS /bin/bash).
# SC2034: the globals (ISO_*) are read by the sourcing scripts. SC2016: the
# single-quoted programs are jq and awk, whose $names are their own.
# shellcheck disable=SC2034,SC2016

if ! declare -F checkout_facts >/dev/null 2>&1; then
  # shellcheck source=lib/hook-core.sh
  . "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/hook-core.sh"
fi

# The 2.x state this file replaced — the /tmp write ledger, the isolation
# marker, the implement marker — is not read: 3.0 ships without the one-
# release import shim (#266), and update tells the user to finish open
# sessions first.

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

# session_format <home> <session id> -> sets _SE_FILE, the session's file,
# and _SE_FMT, its format: jsonl when <id>.jsonl exists (deprecated, #842),
# else tsv. Every reader and writer picks the file here. _SE_TSV: the
# session's .tsv when a jsonl session has one too, which the jq readers
# merge in (_session_jq_input); else "". With no jq, every session is a tsv
# one: its .jsonl cannot be read, so nothing may write to a session that has
# one (session_needs_jq). Fails on an id that cannot be a file name.
session_format() {
  local dir
  case "$2" in
    ''|.*|*[!A-Za-z0-9._:-]*) return 1 ;;
  esac
  dir=$(session_dir "$1")
  _SE_TSV=""
  if [ -f "$dir/$2.jsonl" ] && command -v jq >/dev/null 2>&1; then
    _SE_FILE="$dir/$2.jsonl" _SE_FMT=jsonl
    [ -f "$dir/$2.tsv" ] && _SE_TSV="$dir/$2.tsv"
  else
    _SE_FILE="$dir/$2.tsv" _SE_FMT=tsv
  fi
  return 0
}

# session_needs_jq <home> <session id> -> 0 when jq is missing and the
# session has a .jsonl file (deprecated, #842), which only jq reads. Such a
# session is left alone until jq is back: the appends refuse it, the
# isolation guards and the stop gate do nothing for it, as before #830, and
# set-isolation.sh refuses it. A write to its .tsv could contradict what the
# .jsonl records (a worktree decision turned into develop, say), and the
# readers with jq would merge both.
session_needs_jq() {
  command -v jq >/dev/null 2>&1 && return 1
  case "$2" in
    ''|.*|*[!A-Za-z0-9._:-]*) return 1 ;;
  esac
  [ -f "$(session_dir "$1")/$2.jsonl" ]
}

# session_file <home> <session id> -> the file's path (session_format). Fails
# on an id that cannot be a file name.
session_file() {
  session_format "$1" "$2" || return 1
  printf '%s\n' "$_SE_FILE"
}

# _session_read <home> <session id> -> session_format, and 0 when the file
# exists. A query with no file prints nothing.
_session_read() {
  session_format "$1" "$2" && [ -f "$_SE_FILE" ]
}

# session_keep <home> <session id> <root> <rel> -> "kept:<id>": copies the
# file as it is now to <session dir>/<session id>.blobs/<id>, <id> being the
# blob id of its bytes (computed, not written to the object store). The
# Bash-write snapshot when the object store is read-only (mark-code-changed.sh
# snapshot_blob); session-clean removes the directory with the file. Fails
# when the copy cannot be written.
session_keep() {
  local dir id
  session_format "$1" "$2" || return 1
  dir="${_SE_FILE%.*}.blobs"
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
  case "$3" in ''|*[!0-9a-f]*) return 1 ;; esac
  session_format "$1" "$2" || return 1
  [ -f "${_SE_FILE%.*}.blobs/$3" ] || return 1
  printf '%s\n' "${_SE_FILE%.*}.blobs/$3"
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

# _session_esc <value> -> sets _SE_ESC to the value escaped for a TSV field:
# "\" as "\\", a tab as "\t", a newline as "\n".
_session_esc() {
  local b=\\ tb=$'\t' nl=$'\n'
  _SE_ESC=$1
  case $_SE_ESC in
    *"$b"*|*"$tb"*|*"$nl"*) ;;
    *) return 0 ;;
  esac
  _SE_ESC=${_SE_ESC//"$b"/"$b$b"}
  _SE_ESC=${_SE_ESC//"$tb"/"${b}t"}
  _SE_ESC=${_SE_ESC//"$nl"/"${b}n"}
}

# _session_line <type> [key=value...] -> sets _SE_LINE to the event as one
# line of _SE_FMT, dated _SE_AT. In .jsonl, "at" comes last and "pairs" is a
# number, as the jq writer made them. Fails on a type or key that is not one.
_session_line() {
  local LC_ALL=C t="$1" kv k v line
  case "$t" in ''|[!a-z]*|*[!a-z-]*) return 1 ;; esac
  shift
  if [ "$_SE_FMT" = tsv ]; then
    line="$t"$'\t'"$_SE_AT"
  else
    line="{\"t\":\"$t\""
  fi
  for kv in "$@"; do
    case "$kv" in *=*) ;; *) return 1 ;; esac
    k=${kv%%=*} v=${kv#*=}
    case "$k" in ''|t|at|[!a-z]*|*[!a-z_]*) return 1 ;; esac
    if [ "$_SE_FMT" = tsv ]; then
      _session_esc "$v"
      line="$line"$'\t'"$k=$_SE_ESC"
    elif [ "$k" = pairs ] && case "$v" in ''|*[!0-9]*|0?*) false ;; esac; then
      line="$line,\"$k\":$v"
    else
      case $v in
        *[\\\"$_JS_CTRL]*) line="$line,\"$k\":$(json_str "$v")" ;;
        *) line="$line,\"$k\":\"$v\"" ;;
      esac
    fi
  done
  if [ "$_SE_FMT" = tsv ]; then
    _SE_LINE="$line"$'\t'.
  else
    _SE_LINE="$line,\"at\":$_SE_AT}"
  fi
}

# session_append <home> <session id> <type> [key=value...]: appends the
# event with "at" set to now, as one line. Fails on a bad type or key.
# Deprecated form: session_append <home> <session id> <json object>, which
# needs jq; it fails on anything but an object with a string "t", and in a
# .tsv session on a value that is an array or object.
session_append() {
  local home="$1" sid="$2" out
  session_format "$home" "$sid" && ! session_needs_jq "$home" "$sid" || return 1
  shift 2
  [ "$#" -gt 0 ] || return 1
  case "$1" in
    *'{'*)
      command -v jq >/dev/null 2>&1 || return 1
      if [ "$_SE_FMT" = jsonl ]; then
        out=$(printf '%s' "$1" | jq -c --argjson at "$(date +%s)" \
          'if type == "object" and (.t | type) == "string" then . + {at: $at} else error("not an event") end' 2>/dev/null) || return 1
        case "$out" in *$'\n'*) return 1 ;; esac
        _session_write "$_SE_FILE" "$out"
        return
      fi
      out=$(printf '%s' "$1" | jq -r 'if type == "object" and (.t | type) == "string" then
          [.t] + [to_entries[] | select(.key != "t" and .key != "at" and .value != null)
            | .key + "=" + (if (.value | type) == "string" then .value
                elif (.value | type) == "number" or (.value | type) == "boolean" then .value | tojson
                else error("not a scalar") end)] | @sh
        else error("not an event") end' 2>/dev/null) || return 1
      eval "set -- $out"
      ;;
  esac
  _SE_AT=$(date +%s)
  _session_line "$@" || return 1
  _session_write "$_SE_FILE" "$_SE_LINE"
}

# session_append_many <home> <session id> <type> [key=value...] <type>
# [key=value...] ...: session_append for each event, all with the same "at":
# a hook recording many events at once (mark-code-changed.sh, a Bash command
# writing many files) pays for one call, not one per event (#277). An
# argument without "=" starts the next event. An event with a bad type or
# key is dropped. Each line is still its own append.
session_append_many() {
  local first=1
  local -a ev
  session_format "$1" "$2" && ! session_needs_jq "$1" "$2" || return 1
  shift 2
  _SE_AT=$(date +%s)
  while [ "$#" -gt 0 ]; do
    ev=("$1")
    shift
    while [ "$#" -gt 0 ]; do
      case "$1" in
        *=*) ev+=("$1"); shift ;;
        *) break ;;
      esac
    done
    _session_line "${ev[@]}" || continue
    if [ "$first" = 1 ]; then
      _session_write "$_SE_FILE" "$_SE_LINE" || return 1
      first=0
    else
      printf '%s\n' "$_SE_LINE" >> "$_SE_FILE" || return 1
    fi
  done
}

# --- readers --------------------------------------------------------------------
# Each query below has a jq program for a .jsonl session and an awk program
# for a .tsv one, with the same output (lib/tests/session-event-tsv.test.sh).

# jq: the events of a file, read with -R. A line that is not a JSON object
# (a truncated last line, garbage) is skipped.
SESSION_EVENTS_JQ='inputs | try fromjson catch empty | select(type == "object" and (.t | type) == "string")'

# session_query <home> <session id> <jq program over $ev, the event array>
# [jq args...] -> the program's raw output; nothing when the file is absent.
# Deprecated: it reads a .jsonl session only, and prints nothing for a .tsv
# one. Use the named queries below.
session_query() {
  local prog="$3"
  _session_read "$1" "$2" || return 0
  [ "$_SE_FMT" = jsonl ] || return 0
  shift 3
  if [ -n "$_SE_TSV" ]; then
    _session_jq_input | jq -r -R -n "$@" "($SESSION_EVENTS_MERGED_JQ) as \$ev | $prog" 2>/dev/null || true
  else
    jq -r -R -n "$@" "[$SESSION_EVENTS_JQ] as \$ev | $prog" "$_SE_FILE" 2>/dev/null || true
  fi
}

# _session_jq_input -> a jsonl session that has a .tsv too: the .tsv's events
# as JSON lines, then the .jsonl's lines. SESSION_EVENTS_MERGED_JQ parses
# them and sorts them by "at", stable: an event with no numeric "at" counts
# as 0, and on a tie the .tsv one, written first, comes first.
SESSION_EVENTS_MERGED_JQ="[$SESSION_EVENTS_JQ] | sort_by((.at | numbers) // 0)"
_session_jq_input() {
  session_file_events "$_SE_TSV"
  cat "$_SE_FILE"
  printf '\n'
}

# awk: the parser every TSV query starts with. se_event() reads the current
# line into T (the type), AT (the epoch seconds, as written) and F[key]
# (the unescaped values; FK[1..FN] the keys in line order), and fails on a
# line that is not a complete event. g(key) is F[key], or "" when absent:
# a membership test, so a missing key is not created. POSIX awk only: no
# gawk extension, and no `x[k] = (k in x) ? ...` (#817: mawk builds x[k]
# before it tests it). The callers run it with LC_ALL=C, so every offset
# counts bytes.
SE_AWK='BEGIN { FS = "\t" }
function se_unesc(s,   out, i, c) {
  if (index(s, "\\") == 0) return s
  out = ""
  while ((i = index(s, "\\")) > 0) {
    out = out substr(s, 1, i - 1)
    c = substr(s, i + 1, 1)
    if (c == "t") out = out "\t"
    else if (c == "n") out = out "\n"
    else out = out c
    s = substr(s, i + 2)
  }
  return out s
}
function se_event(   i, p, k) {
  if (NF < 3 || $NF != "." || $1 !~ /^[a-z][a-z-]*$/ || $2 !~ /^(0|[1-9][0-9]*)$/) return 0
  split("", F)
  FN = 0
  for (i = 3; i < NF; i++) {
    p = index($i, "=")
    if (p < 2) return 0
    k = substr($i, 1, p - 1)
    if (!(k in F)) FK[++FN] = k
    F[k] = se_unesc(substr($i, p + 1))
  }
  T = $1
  AT = $2
  return 1
}
function g(k) { if (k in F) return F[k]; return "" }
'

# awk: se_js(s), s as a JSON string literal, escaped as jq escapes it.
SE_AWK_JSON='BEGIN {
  for (i = 1; i < 32; i++) { c = sprintf("%c", i); SE_JE[c] = sprintf("\\u%04x", i); SE_CTL = SE_CTL c }
  c = sprintf("%c", 127); SE_JE[c] = "\\u007f"; SE_CTL = "[" SE_CTL c "]"
  SE_JE["\""] = "\\\""; SE_JE["\\"] = "\\\\"
  SE_JE[sprintf("%c", 8)] = "\\b"; SE_JE["\t"] = "\\t"; SE_JE["\n"] = "\\n"
  SE_JE[sprintf("%c", 12)] = "\\f"; SE_JE["\r"] = "\\r"
}
function se_js(s,   out, i, c) {
  if (s !~ SE_CTL && index(s, "\"") == 0 && index(s, "\\") == 0) return "\"" s "\""
  out = ""
  for (i = 1; i <= length(s); i++) {
    c = substr(s, i, 1)
    if (c in SE_JE) out = out SE_JE[c]
    else out = out c
  }
  return "\"" out "\""
}
'

# _session_awk <program> [file...] -> runs SE_AWK and <program> over the
# files (default: the session's), bytewise.
_session_awk() {
  local prog="$1"
  shift
  LC_ALL=C awk "$SE_AWK$prog" "${@:-$_SE_FILE}"
}

# session_events <home> <session id> -> the parsed events, one JSON object
# per line. A .tsv event prints as the .jsonl writer stores it: "t", the
# fields in order, then "at"; "at" and a whole-number "pairs" as numbers.
session_events() {
  _session_read "$1" "$2" || return 0
  if [ -n "$_SE_TSV" ]; then
    _session_jq_input | jq -r -R -n "($SESSION_EVENTS_MERGED_JQ)[] | tojson" 2>/dev/null || true
    return
  fi
  session_file_events "$_SE_FILE"
}

# session_file_events <file> -> session_events of a state file named by its
# path, .jsonl or .tsv (by its extension): for a test or a person reading
# one.
session_file_events() {
  [ -f "$1" ] || return 0
  case "$1" in
    *.jsonl)
      jq -r -R -n "[$SESSION_EVENTS_JQ] as \$ev | \$ev[] | tojson" "$1" 2>/dev/null || true
      return
      ;;
  esac
  _session_awk "$SE_AWK_JSON"'
    se_event() {
      printf "{\"t\":%s", se_js(T)
      for (i = 1; i <= FN; i++) {
        k = FK[i]
        if (k == "pairs" && F[k] ~ /^(0|[1-9][0-9]*)$/) printf ",%s:%s", se_js(k), F[k]
        else printf ",%s:%s", se_js(k), se_js(F[k])
      }
      printf ",\"at\":%s}\n", AT
    }' "$1"
}

# session_armed_roots <home> <session id> [scope] [idle] -> each checkout
# with a code write after its last verified event, in first-written order:
# a checkout's place is that of its first code write, whatever came before
# it, a `verified` event included (#862), and a later write keeps it there.
# <scope> says which writes arm it (R16):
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
  _session_read "$1" "$2" || return 0
  if [ "$_SE_FMT" = jsonl ]; then
    session_query "$1" "$2" '
      reduce $ev[] as $e ({order: [], roots: {}, stopped: {}, last: {}};
        (($e.agent // "") | if type == "string" then . else "" end) as $a
        | if $e.t == "agent-stop" then
          (if $a != "" then .stopped[$a] = true else .stopped |= map_values(true) end)
        elif ($e.root | type) != "string" then .
        elif $e.t == "verified" then
          (if (.roots | has($e.root)) | not then .
           elif $a == "" then .roots[$e.root] = {main: false, agents: {}}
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
    return
  fi
  # known[r]: the root has a state (jq: .roots has it), set only by its first
  # code write, which also puts it in ord; a verified before it is a no-op.
  # ag[r, a]: subagent a's write arms r; nag[r] counts them. The clock is
  # read only for the idle rule: bash 5's EPOCHSECONDS, else date.
  local now=0
  if [ "${3:-}" = main ] && [ "${4:-0}" != 0 ]; then
    now=${EPOCHSECONDS:-$(date +%s)}
  fi
  SE_SCOPE="${3:-}" SE_IDLE="${4:-0}" SE_NOW="$now" _session_awk '
    se_event() {
      a = g("agent")
      if (T == "agent-stop") {
        if (a != "") stopped[a] = 1
        else for (x in stopped) stopped[x] = 1
        next
      }
      if (!("root" in F)) next
      r = F["root"]
      if (T == "verified") {
        if (!(r in known)) next
        if (a == "") {
          main[r] = 0
          nd = 0
          for (k in ag) if (index(k, r SUBSEP) == 1) drop[++nd] = k
          for (i = 1; i <= nd; i++) delete ag[drop[i]]
          nag[r] = 0
        } else if ((r, a) in ag) {
          delete ag[r, a]
          nag[r]--
        }
        next
      }
      if (T == "write" && g("kind") == "code") {
        if (!(r in known)) { known[r] = 1; ord[++n] = r }
        if (a == "") main[r] = 1
        else {
          if (!((r, a) in ag)) { ag[r, a] = 1; nag[r]++ }
          stopped[a] = 0
          last[a] = AT + 0
        }
      }
    }
    END {
      sc = ENVIRON["SE_SCOPE"] ""
      idle = ENVIRON["SE_IDLE"] + 0
      now = ENVIRON["SE_NOW"] + 0
      want = sc
      if (substr(want, 1, 6) == "agent:") want = substr(want, 7)
      for (i = 1; i <= n; i++) {
        r = ord[i]
        ok = 0
        if (sc == "") ok = (main[r] == 1 || nag[r] > 0)
        else if (sc == "own") ok = (main[r] == 1)
        else if (sc == "main") {
          ok = (main[r] == 1)
          if (!ok) for (k in ag) if (index(k, r SUBSEP) == 1) {
            a = substr(k, length(r) + 2)
            if (stopped[a] == 1 || (idle > 0 && now - last[a] >= idle)) ok = 1
          }
        } else ok = ((r, want) in ag)
        if (ok) print r
      }
    }'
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
  _session_read "$1" "$2" || return 0
  if [ "$_SE_FMT" = jsonl ]; then
    session_query "$1" "$2" "$SESSION_WRITES_JQ"'
      | select($ag == "" or (.agent // "") == $ag)
      | if $r == "" then .root + "\t" + .rel
        elif .root == $r then .rel
        elif (.root | startswith($r + "/")) then .root[($r | length) + 1:] + "/" + .rel
        else empty end' --arg r "${3:-}" --arg ag "${4:-}"
  else
    SE_R="${3:-}" SE_AG="${4:-}" _session_awk '
      BEGIN { rr = ENVIRON["SE_R"] ""; af = ENVIRON["SE_AG"] "" }
      se_event() && T == "write" && ("root" in F) && ("rel" in F) {
        if (af != "" && g("agent") != af) next
        r = F["root"]
        p = F["rel"]
        if (rr == "") print r "\t" p
        else if (r == rr) print p
        else if (index(r, rr "/") == 1) print substr(r, length(rr) + 2) "/" p
      }'
  fi | LC_ALL=C sort -u
}

# session_write_roots_under <home> <session id> <root> -> each checkout below
# <root> (its path starts with <root>/) that the session wrote in, sorted
# and unique: the stamp's nested checkouts (lib/stop-gate/stamp.sh).
session_write_roots_under() {
  _session_read "$1" "$2" || return 0
  if [ "$_SE_FMT" = jsonl ]; then
    session_query "$1" "$2" '
      [$ev[] | select(.t == "write" and (.root | type) == "string" and (.root | startswith($r + "/"))) | .root]
      | unique[]' --arg r "$3"
  else
    SE_R="$3" _session_awk '
      BEGIN { rr = ENVIRON["SE_R"] "/" }
      se_event() && T == "write" && ("root" in F) && index(F["root"], rr) == 1 { print F["root"] }' \
      | LC_ALL=C sort -u
  fi
}

# session_stamp_facts <home> <session id> <root> <nested roots file> -> the
# session's writes in <root> and in the checkouts the file lists (one per
# line), as one JSON object {last, files, writes}: the latest code write's
# time (1e18 for one with no time, so it is never before a run; 0 with no
# code write), the code files, and every write of any kind as {path, at}
# (at 1e18 when missing), each path relative to <root>
# (lib/stop-gate/stamp.sh).
session_stamp_facts() {
  _session_read "$1" "$2" || return 0
  if [ "$_SE_FMT" = jsonl ]; then
    session_query "$1" "$2" '
      ($nr | split("\n") | map(select(. != ""))) as $nested
      | [$ev[] | select(.t == "write" and (.root | type) == "string" and (.rel | type) == "string")
        | . as $w | select($w.root == $r or any($nested[]; . == $w.root))
        | . + {path: (if .root == $r then .rel else (.root | ltrimstr($r + "/")) + "/" + .rel end)}]
      | {last: (map(select(.kind == "code") | (.at | numbers) // 1e18) | max // 0),
         files: map(select(.kind == "code") | .path),
         writes: map({path, at: ((.at | numbers) // 1e18)})}
      | tojson' --arg r "$3" --rawfile nr "$4"
    return
  fi
  SE_R="$3" SE_NR="$4" _session_awk "$SE_AWK_JSON"'
    BEGIN {
      rr = ENVIRON["SE_R"] ""
      nf = ENVIRON["SE_NR"] ""
      while ((getline line < nf) > 0) if (line != "") nest[line] = 1
      close(nf)
      last = ""
    }
    se_event() && T == "write" && ("root" in F) && ("rel" in F) {
      r = F["root"]
      if (r != rr && !(r in nest)) next
      if (r == rr) p = F["rel"]
      else {
        p = r
        if (index(p, rr "/") == 1) p = substr(p, length(rr) + 2)
        p = p "/" F["rel"]
      }
      if (g("kind") == "code") {
        files[++nfi] = p
        if (last == "" || AT + 0 > last + 0) last = AT
      }
      wp[++nw] = p
      wat[nw] = AT
    }
    END {
      printf "{\"last\":%s,\"files\":[", (last == "" ? "0" : last)
      for (i = 1; i <= nfi; i++) printf "%s%s", (i > 1 ? "," : ""), se_js(files[i])
      printf "],\"writes\":["
      for (i = 1; i <= nw; i++) printf "%s{\"path\":%s,\"at\":%s}", (i > 1 ? "," : ""), se_js(wp[i]), wat[i]
      printf "]}\n"
    }'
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
  _session_read "$1" "$2" || return 0
  if [ "$_SE_FMT" = jsonl ]; then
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
    return
  fi
  # A `pre` without a blob reads "null", as jq prints a missing one.
  _session_awk '
    se_event() && (T == "pre" || T == "write") && ("root" in F) && ("rel" in F) {
      k = F["root"] "\t" F["rel"]
      if (T == "pre") {
        if (!("blob" in F)) b = "null"
        else if (F["blob"] == "") b = "-"
        else b = F["blob"]
        pre[k] = b
      } else if (g("via") == "bash" && ("blob" in F)) {
        a = F["blob"]
        if (a == "") a = "-"
        if (k in pre) b = pre[k]
        else if (k in last) b = last[k]
        else b = "?"
        print k "\t" b "\t" a
        last[k] = a
        delete pre[k]
      } else {
        delete pre[k]
        delete last[k]
      }
    }'
}

# session_content_checked <home> <session id> -> one
# `<root>\t<rel>\t<blob>\t<pairs>\t<sig>` line per file with a `checked`
# event, from its last one: what the Stop gate's content checks last passed
# (lib/stop-gate/content.sh). An event with a field missing or of the wrong
# type ("pairs" not a whole number), or a tab or newline in one, is dropped,
# so the file is judged again.
session_content_checked() {
  _session_read "$1" "$2" || return 0
  if [ "$_SE_FMT" = jsonl ]; then
    session_query "$1" "$2" '
      reduce ($ev[] | select(.t == "checked" and (.pairs | type) == "number"
          and ([.root, .rel, .blob, .sig] | all(type == "string" and (test("[\t\n]") | not))))) as $e ({};
        .[$e.root + "\t" + $e.rel] = $e.blob + "\t" + ($e.pairs | tostring) + "\t" + $e.sig)
      | to_entries[] | .key + "\t" + .value'
    return
  fi
  _session_awk '
    se_event() && T == "checked" && ("pairs" in F) && F["pairs"] ~ /^(0|[1-9][0-9]*)$/ \
        && ("root" in F) && ("rel" in F) && ("blob" in F) && ("sig" in F) {
      if ((F["root"] F["rel"] F["blob"] F["sig"]) ~ /[\t\n]/) next
      k = F["root"] "\t" F["rel"]
      if (!(k in v)) o[++n] = k
      v[k] = F["blob"] "\t" F["pairs"] "\t" F["sig"]
    }
    END { for (i = 1; i <= n; i++) print o[i] "\t" v[o[i]] }'
}

# session_seen <home> <session id> <kind> <root> <rel> <agent> [via] -> 0 when
# the same write is already recorded since <root>'s last verified event, and,
# for a subagent's write, since that subagent's last `agent-stop` (R16: a
# resumed subagent's first write records it as running again).
session_seen() {
  local out
  _session_read "$1" "$2" || return 1
  if [ "$_SE_FMT" = jsonl ]; then
    out=$(session_query "$1" "$2" '
      reduce ($ev[] | select(.root == $r or .t == "agent-stop")) as $e (false;
        if $e.t == "verified" then false
        elif $e.t == "agent-stop" then
          (if $a != "" and (($e.agent // "") == "" or $e.agent == $a) then false else . end)
        elif $e.t == "write" and $e.rel == $p and $e.kind == $k and ($e.agent // "") == $a
          and ($e.via // "") == $v then true
        else . end)' --arg k "$3" --arg r "$4" --arg p "$5" --arg a "$6" --arg v "${7:-}")
  else
    out=$(SE_K="$3" SE_R="$4" SE_P="$5" SE_A="$6" SE_V="${7:-}" _session_awk '
      BEGIN {
        k = ENVIRON["SE_K"] ""; r = ENVIRON["SE_R"] ""; p = ENVIRON["SE_P"] ""
        a = ENVIRON["SE_A"] ""; v = ENVIRON["SE_V"] ""; s = 0
      }
      se_event() && ((("root" in F) && F["root"] == r) || T == "agent-stop") {
        if (T == "verified") s = 0
        else if (T == "agent-stop") {
          w = g("agent")
          if (a != "" && (w == "" || w == a)) s = 0
        } else if (T == "write" && ("rel" in F) && F["rel"] == p && ("kind" in F) && F["kind"] == k \
            && g("agent") == a && g("via") == v) s = 1
      }
      END { print (s ? "true" : "false") }')
  fi
  [ "$out" = true ]
}

# session_seen_many <home> <session id> [<kind> <root> <rel> <agent> <via>]...
# -> the index (from 0) of each five-argument entry session_seen would find,
# one per line, from one read of the file: a hook recording many writes at
# once asks once (#277).
session_seen_many() {
  local home="$1" sid="$2" cands="" i
  _session_read "$home" "$sid" || return 0
  shift 2
  [ "$#" -ge 5 ] || return 0
  if [ "$_SE_FMT" = jsonl ]; then
    cands=$(jq -nc '$ARGS.positional | [range(0; length; 5) as $i | .[$i:$i + 5]]' --args "$@") || return 0
    session_query "$home" "$sid" '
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
      | .key' --argjson c "$cands"
    return
  fi
  # The entries go to awk on stdin, one escaped TSV line each, ahead of the
  # session file. A write is seen while the generation of its root (bumped
  # by a verified event) and, for a subagent's, of its agent and of every
  # agent (bumped by an agent-stop with and without "agent") are those it
  # was recorded under.
  while [ "$#" -ge 5 ]; do
    for i in 1 2 3 4 5; do
      _session_esc "$1"
      shift
      cands="$cands$_SE_ESC"
      [ "$i" = 5 ] && cands="$cands"$'\n' || cands="$cands"$'\t'
    done
  done
  printf '%s' "$cands" | _session_awk '
    FNR == 1 { part++ }
    part == 1 {
      nc = FNR
      ck[FNR] = se_unesc($1) SUBSEP se_unesc($2) SUBSEP se_unesc($3) SUBSEP se_unesc($4) SUBSEP se_unesc($5)
      cr[FNR] = se_unesc($2) ""
      ca[FNR] = se_unesc($4) ""
      next
    }
    se_event() {
      if (T == "agent-stop") {
        a = g("agent")
        if (a == "") gall++
        else agen[a]++
        next
      }
      if (!("root" in F)) next
      r = F["root"]
      if (T == "verified") { rgen[r]++; next }
      if (T == "write" && ("kind" in F) && ("rel" in F)) {
        a = g("agent")
        key = F["kind"] SUBSEP r SUBSEP F["rel"] SUBSEP a SUBSEP g("via")
        wr[key] = rgen[r] + 0
        wa[key] = agen[a] + 0
        wg[key] = gall + 0
      }
    }
    END {
      for (i = 1; i <= nc; i++) {
        key = ck[i]
        if (!(key in wr)) continue
        if (wr[key] != rgen[cr[i]] + 0) continue
        if (ca[i] != "" && (wa[key] != agen[ca[i]] + 0 || wg[key] != gall + 0)) continue
        print i - 1
      }
    }' - "$_SE_FILE"
}

# session_isolation_last <home> <session id> -> the session's last isolation
# event as `<mode>\037<path>\037<at>\037<prompt>\037<branch>\037<note>` (the free-text note last,
# as a reader of one line loses what follows a line break in it) (\037, not a tab: IFS
# whitespace collapses, so an empty mode would shift the fields); nothing
# without one.
session_isolation_last() {
  _session_read "$1" "$2" || return 0
  if [ "$_SE_FMT" = jsonl ]; then
    session_query "$1" "$2" '
      [$ev[] | select(.t == "isolation")] | last // empty
      | [(.mode // "" | tostring), (.path // "" | tostring), (.at // 0 | tostring), (.prompt // "" | tostring), (.branch // "" | tostring), (.note // "" | tostring)]
      | join("\u001f")'
    return
  fi
  _session_awk '
    se_event() && T == "isolation" { m = g("mode"); pth = g("path"); at = AT; nt = g("note"); pr = g("prompt"); br = g("branch"); has = 1 }
    END { if (has) print m "\037" pth "\037" at "\037" pr "\037" br "\037" nt }'
}

# session_isolation <home> <session id> -> sets ISO_MODE (develop, worktree,
# or empty) and ISO_PATH from the session's last isolation event. A subagent
# reads its parent's, by the shared session id. The decision has no age
# limit: a session resumed the next day under the same id keeps its answer,
# and no other session's answer is ever read (#146, #416). Nor does a worktree
# removed after its merge end a worktree decision (#622): the session chose
# worktree mode, not that one tree. ISO_PATH is then empty and ISO_GONE_PATH
# names the tree that is gone, so a block can route the edit to a new one.
# ISO_PROMPT: the one user prompt the decision covers, empty for a person's
# answer, which covers the session (isolation_for_prompt). ISO_BRANCH: the one
# branch of the main checkout the decision covers, empty when it covers every
# branch (isolation_for_branch).
session_isolation() {
  local out mode path at note prompt branch
  ISO_MODE="" ISO_PATH="" ISO_GONE_PATH="" ISO_PROMPT="" ISO_BRANCH=""
  out=$(session_isolation_last "$1" "$2")
  [ -n "$out" ] || return 0
  IFS=$'\037' read -r mode path at prompt branch note <<< "$out"
  case "$at" in ''|*[!0-9]*) return 0 ;; esac
  # Only an absolute path is checked: a relative one would be judged against
  # whatever directory the reader runs in.
  if [ "$mode" = worktree ] && [ "${path#/}" != "$path" ] && [ ! -d "$path" ]; then
    ISO_GONE_PATH="$path" path=""
  fi
  ISO_MODE="$mode" ISO_PATH="$path" ISO_PROMPT="$prompt" ISO_BRANCH="$branch"
}

# isolation_for_prompt <prompt_id> -> after session_isolation: a decision
# recorded for one user prompt (a small change, not asked about, #847) is no
# decision for any other. The harness gives every tool call the id of the
# prompt it works on, a subagent's included, so this needs no memory of the
# model's: it holds after a compaction and inside a pipeline skill.
isolation_for_prompt() {
  [ -z "$ISO_PROMPT" ] || [ "$ISO_PROMPT" = "$1" ] || ISO_MODE="" ISO_PATH=""
  return 0
}

# isolation_for_branch <main checkout> -> after session_isolation: a decision
# recorded for one branch (feature-implement Step 0's "Current branch",
# set-isolation.sh --this-branch, #825) is no decision once the main
# checkout's HEAD is on another branch or detached. One git call, made only
# for such a decision.
isolation_for_branch() {
  [ -n "$ISO_BRANCH" ] || return 0
  [ "$(git -C "$1" symbolic-ref -q --short HEAD 2>/dev/null)" = "$ISO_BRANCH" ] || ISO_MODE="" ISO_PATH=""
  return 0
}

# isolation_from_env -> after session_isolation: a session with no recorded
# decision takes MYSPEC_ISOLATION=develop, the answer the person gave when
# they started a run that cannot ask, such as claude -p (#778). Only the
# hooks call it: set-isolation.sh must see the recorded decision alone.
isolation_from_env() {
  [ -z "$ISO_MODE" ] && [ "${MYSPEC_ISOLATION:-}" = develop ] && ISO_MODE=develop
  return 0
}

# session_visibility <home> <session id> <host/owner/repo> -> the last
# visibility recorded for the repository; nothing without one
# (hooks/guard-public-posts.sh).
session_visibility() {
  _session_read "$1" "$2" || return 0
  if [ "$_SE_FMT" = jsonl ]; then
    session_query "$1" "$2" \
      '[$ev[] | select(.t == "visibility" and .repo == $r) | .value | strings] | last // empty' --arg r "$3"
    return
  fi
  SE_R="$3" _session_awk '
    BEGIN { rp = ENVIRON["SE_R"] "" }
    se_event() && T == "visibility" && ("repo" in F) && F["repo"] == rp && ("value" in F) { v = F["value"]; has = 1 }
    END { if (has) print v }'
}

# session_notice_count <home> <session id> <what> -> how many `notice`
# events name <what>; nothing when the session has no file
# (hooks/guard-worktree-context.sh).
session_notice_count() {
  _session_read "$1" "$2" || return 0
  if [ "$_SE_FMT" = jsonl ]; then
    session_query "$1" "$2" '[$ev[] | select(.t == "notice" and .what == $w)] | length' --arg w "$3"
    return
  fi
  SE_W="$3" _session_awk '
    BEGIN { w = ENVIRON["SE_W"] ""; c = 0 }
    se_event() && T == "notice" && ("what" in F) && F["what"] == w { c++ }
    END { print c }'
}

# _session_claim_paths <home> <session id> <since epoch> -> each checkout
# (root) and isolation worktree (path) the session's events at or after
# <since> name, sorted and unique.
_session_claim_paths() {
  _session_read "$1" "$2" || return 0
  if [ "$_SE_FMT" = jsonl ]; then
    session_query "$1" "$2" '
      [$ev[] | select((.at // 0) >= $s) | .root, .path
        | select(type == "string" and . != "")] | unique[]' --argjson s "$3"
    return
  fi
  SE_SINCE="$3" _session_awk '
    BEGIN { s = ENVIRON["SE_SINCE"] + 0 }
    se_event() && AT + 0 >= s {
      if (g("root") != "") print F["root"]
      if (g("path") != "") print F["path"]
    }' | LC_ALL=C sort -u
}

# session_ids <home> -> the id of every session with a state file, .jsonl or
# .tsv, sorted, once each.
session_ids() {
  local dir f id
  dir=$(session_dir "$1")
  for f in "$dir"/*.jsonl "$dir"/*.tsv; do
    [ -f "$f" ] || continue
    id=${f##*/}
    printf '%s\n' "${id%.*}"
  done | LC_ALL=C sort -u
}

# session_claims <home> <since epoch> <path>... -> 0 when any session's event
# at or after <since> names one of the paths, or a path under one, as the
# checkout it wrote in or verified (root) or its isolation worktree (path).
# The unattended branch cleanup asks it before removing a worktree. Files
# last modified before <since> are skipped unread. A recorded path is
# compared as written and resolved (pwd -P): set-isolation.sh stores
# --worktree-path as given, which may run through a symlink (/tmp on macOS).
session_claims() {
  local home="$1" since="$2" id t rec w x phys
  shift 2
  while IFS= read -r id; do
    session_format "$home" "$id" || continue
    t=$(mtime_of "$_SE_FILE")
    [ "$t" -ge "$since" ] || continue
    rec=$(_session_claim_paths "$home" "$id" "$since")
    while IFS= read -r x; do
      [ -n "$x" ] || continue
      phys=$(cd "$x" 2>/dev/null && pwd -P) || phys=""
      for w in "$@"; do
        case "$x/" in "$w"/*) return 0 ;; esac
        [ -n "$phys" ] && case "$phys/" in "$w"/*) return 0 ;; esac
      done
    done <<< "$rec"
  done < <(session_ids "$home")
  return 1
}

# session_implement_started <home> <session id> -> the time of the session's
# last implement event when it is a start; nothing otherwise.
session_implement_started() {
  _session_read "$1" "$2" || return 0
  if [ "$_SE_FMT" = jsonl ]; then
    session_query "$1" "$2" '
      [$ev[] | select(.t == "implement")] | last // empty
      | select(.state == "start") | .at | numbers | floor'
    return
  fi
  _session_awk '
    se_event() && T == "implement" { st = g("state"); at = AT; has = 1 }
    END { if (has && st == "start") print at }'
}

# session_implement_active <home> <session id> -> 0 while the session's last
# implement event is a start no older than HOOK_DECISION_TTL (and not dated
# in the future). An older start is a crashed run and counts for nothing.
session_implement_active() {
  local at age
  at=$(session_implement_started "$1" "$2")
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
      [ -n "${2:-}" ] || { echo "usage: session-event.sh [--root <dir>] append <session_id> <type> [key=value...] | events <session_id>" >&2; exit 1; }
      SE_HOME=$(session_home "$SE_ROOT") || { echo "session-event: $SE_ROOT is in no checkout" >&2; exit 1; }
      session_format "$SE_HOME" "$2" || { echo "session-event: bad session id '$2'" >&2; exit 1; }
      if session_needs_jq "$SE_HOME" "$2" || { case "${3:-}" in *'{'*) true ;; *) false ;; esac \
          && ! command -v jq >/dev/null 2>&1; }; then
        echo "session-event: jq is required for a .jsonl session and for a JSON event (deprecated)" >&2
        exit 1
      fi
      if [ "$1" = events ]; then
        session_events "$SE_HOME" "$2"
      else
        SE_ID="$2"
        shift 2
        session_append "$SE_HOME" "$SE_ID" "$@" || { echo "session-event: not an event: $*" >&2; exit 1; }
      fi
      ;;
    *)
      echo "usage: session-event.sh [--root <dir>] append|events <session_id> [<type> key=value...] | dir | implement start|stop" >&2
      exit 1
      ;;
  esac
fi
