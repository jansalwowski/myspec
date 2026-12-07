#!/usr/bin/env bash
# Stop the brainstorm server and clean up
# Usage: stop-server.sh <session_dir>
#
# <session_dir> is the session_dir field of start-server.sh's output; its
# screen_dir or state_dir is accepted too and resolves to their parent.
# Kills the server process. Only deletes session directory if it's
# under /tmp (ephemeral). Persistent directories (.myspec/) are
# kept so mockups can be reviewed later.

SESSION_DIR="${1:-}"
while [[ "$SESSION_DIR" == */ && "$SESSION_DIR" != / ]]; do
  SESSION_DIR="${SESSION_DIR%/}"
done

if [[ -z "$SESSION_DIR" ]]; then
  echo '{"error": "Usage: stop-server.sh <session_dir>"}'
  exit 1
fi

# screen_dir (content/) or state_dir (state/) given: use their parent.
case "${SESSION_DIR##*/}" in
  content|state)
    if [[ -d "$(dirname "$SESSION_DIR")/state" ]]; then
      SESSION_DIR="$(dirname "$SESSION_DIR")"
    fi
    ;;
esac

# A stopped /tmp session is deleted, so stopping it again finds nothing: that
# is not a wrong path.
if [[ ! -e "$SESSION_DIR" && "$SESSION_DIR" == /tmp/brainstorm-* ]]; then
  echo '{"status": "not_running"}'
  exit 0
fi

# Without a state/ dir this is not a session: saying not_running would hide a
# wrong path while the real server keeps running.
if [[ ! -d "${SESSION_DIR}/state" ]]; then
  shown="${SESSION_DIR//\\/\\\\}"
  shown="${shown//\"/\\\"}"
  echo "{\"error\": \"No session at ${shown}: no state/ directory. Pass session_dir from the start-server.sh output (a /tmp session is deleted once stopped).\"}"
  exit 1
fi

STATE_DIR="${SESSION_DIR}/state"
PID_FILE="${STATE_DIR}/server.pid"
SERVER_ID_FILE="${STATE_DIR}/server-instance-id"

# shellcheck source=lib/brainstorm-server/server-process.sh
. "$(dirname "$0")/server-process.sh"

if [[ -f "$PID_FILE" ]]; then
  pid=$(cat "$PID_FILE")

  # Refuse to signal a PID we can't prove is our server. A stale pid file may
  # point at an unrelated process after a reboot/PID wraparound.
  if ! is_brainstorm_server "$pid"; then
    rm -f "$PID_FILE" "$SERVER_ID_FILE"
    mark_stopped "stale_pid"
    echo '{"status": "stale_pid"}'
    exit 0
  fi

  # Try to stop gracefully, fallback to force if still alive
  if ! stop_server_process "$pid"; then
    echo '{"status": "failed", "error": "process still running"}'
    exit 1
  fi

  rm -f "$PID_FILE" "$SERVER_ID_FILE" "${STATE_DIR}/server.log"
  mark_stopped "stop-server.sh"

  # Only delete ephemeral /tmp directories
  if [[ "$SESSION_DIR" == /tmp/* ]]; then
    rm -rf "$SESSION_DIR"
  fi

  echo '{"status": "stopped"}'
else
  echo '{"status": "not_running"}'
fi
