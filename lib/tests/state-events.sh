#!/usr/bin/env bash
# state-events.sh
# Sourced by the suites that read a session-state file a hook wrote. Not a
# suite. The file is <session_id>.tsv for a new session (#841), the
# deprecated <session_id>.jsonl only where a fixture created one.
#
#   state_events <file>... -> the events of each file, one JSON object per
#       line, through lib/session-event.sh (session_file_events), so a suite
#       filters them with jq whatever the format. A missing file prints
#       nothing.
#   session_events_under <dir> <session id> -> the same for that session's
#       .tsv in every checkout under <dir>.
#
# bash 3.2 compatible (macOS /bin/bash).

STATE_EVENTS_LIB="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/session-event.sh"

# In a fork and not a new bash: a suite calls this for most of its checks, and
# each program it starts is slow on a Mac (fewer-starts.sh).
state_events() (
  # The lib asks for the directory of its own absolute path.
  # shellcheck disable=SC2317,SC2329 # the lib calls it
  dirname() { printf '%s\n' "${1%/*}"; }
  # shellcheck source=lib/session-event.sh
  . "$STATE_EVENTS_LIB"
  for f in "$@"; do session_file_events "$f"; done
)

session_events_under() {
  local f found=()
  while IFS= read -r f; do found+=("$f"); done \
    < <(find "$1" -path "*/.claude/state/sessions/$2.tsv" 2>/dev/null)
  [ "${#found[@]}" -eq 0 ] || state_events "${found[@]}"
}
