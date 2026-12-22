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
#
# bash 3.2 compatible (macOS /bin/bash).

STATE_EVENTS_LIB="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/session-event.sh"

state_events() {
  # $0 is not the library: sourced as $0, it would run as its CLI.
  # shellcheck disable=SC2016 # expanded by the inner bash
  bash -c '. "$1" && shift && for f in "$@"; do session_file_events "$f"; done' state-events "$STATE_EVENTS_LIB" "$@"
}
