#!/usr/bin/env bash
# session-log.sh
# Completes a session's live log: sets `status: completed`, the topic and the
# feature in its frontmatter, and replaces the body of its `## Outcome`
# section. session-complete runs it instead of an Edit: the log lives in the
# main checkout, and Claude Code refuses Edit and Write there while the
# session is in a worktree it entered with EnterWorktree (#908). A script is
# not refused.
#
# Usage:
#   "${CLAUDE_PLUGIN_ROOT}"/lib/session-log.sh complete <log> <outcome-file> --topic <text> [--feature <name>]
#
# <log>           a live log, directly in the directory `session-event.sh dir`
#                 prints; any other file is refused
# <outcome-file>  the Outcome section's text, without its heading. A line that
#                 is a `# ` or `## ` heading is refused: it would end the
#                 section, and a second run would then leave the rest behind
# --topic         must not start with `auto:`, the hook's placeholder
# --feature       without it, the log's feature stays as it is
#
# Prints the log's path. Running it again replaces the same fields. Everything
# else in the log, `## Files touched` included, stays as it was.
#
# Exit 1 on a bad argument, a log with no frontmatter, or outside a project;
# the log is unchanged then.
#
# bash 3.2 compatible (macOS /bin/bash).

set -euo pipefail

# shellcheck source=lib/session-event.sh
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/session-event.sh"

die() { echo "session-log: $*" >&2; exit 1; }
usage() { die "usage: session-log.sh complete <log> <outcome-file> --topic <text> [--feature <name>]"; }

[ $# -ge 3 ] || usage
[ "$1" = complete ] || usage
LOG="$2" OUTCOME="$3"
shift 3
TOPIC="" FEATURE="" HAS_FEATURE=0
while [ $# -gt 0 ]; do
  [ $# -ge 2 ] || usage
  case "$1" in
    --topic) TOPIC="$2" ;;
    --feature) FEATURE="$2" HAS_FEATURE=1 ;;
    *) usage ;;
  esac
  shift 2
done

[[ "$TOPIC" =~ [^[:space:]] ]] || die "--topic is required"
case "$TOPIC" in auto:*) die "the topic still starts with 'auto:'; name the work" ;; esac
case "$TOPIC$FEATURE" in *$'\n'*) die "topic and feature are one line each" ;; esac

[ -f "$LOG" ] || die "no such log: $LOG"
[ ! -L "$LOG" ] || die "the log is a symlink: $LOG"
case "$LOG" in *.md) ;; *) die "not a session log: $LOG" ;; esac
HOME_DIR=$(session_home "$PWD") || die "not inside a project"
SESSIONS=$(session_dir "$HOME_DIR")
[ "$(dirname "$LOG")" -ef "$SESSIONS" ] || die "$LOG is not a live log in $SESSIONS"

[ -f "$OUTCOME" ] || die "no such outcome file: $OUTCOME"
grep -q '[^[:space:]]' "$OUTCOME" || die "the outcome file is empty: $OUTCOME"
if grep -qE '^##?[[:space:]]' "$OUTCOME"; then
  die "the outcome text has a '# ' or '## ' heading; use '### ' or bold text"
fi

# A double-quoted YAML scalar, the way the hook writes them.
yaml() {
  local v="${1//\\/\\\\}"
  printf '"%s"' "${v//\"/\\\"}"
}

TMP="$LOG.tmp.$$"
trap 'rm -f "$TMP"' EXIT
# The values travel in the environment: awk -v would expand their backslashes.
SL_TOPIC=$(yaml "$TOPIC") SL_FEATURE=$(yaml "$FEATURE") SL_HAS_FEATURE="$HAS_FEATURE" SL_OUTCOME="$OUTCOME" \
awk '
  function outcome(  line) {
    while ((getline line < ENVIRON["SL_OUTCOME"]) > 0) print line
    close(ENVIRON["SL_OUTCOME"])
    print ""
    written = 1
  }
  BEGIN {
    want["status"] = "completed"
    want["topic"] = ENVIRON["SL_TOPIC"]
    if (ENVIRON["SL_HAS_FEATURE"] == 1) want["feature"] = ENVIRON["SL_FEATURE"]
  }
  NR == 1 { if ($0 != "---") exit 3; front = 1; print; next }
  front && $0 == "---" {
    for (k in want) if (!(k in set)) print k ": " want[k]
    front = 0; closed = 1; print; next
  }
  front {
    k = $0; sub(/:.*/, "", k)
    if (k in want) { if (!(k in set)) print k ": " want[k]; set[k] = 1; next }
    print; next
  }
  /^## / {
    skip = 0
    if (!written && $0 ~ /^## Outcome[ \t]*$/) { print; outcome(); skip = 1; next }
  }
  !skip { print }
  END {
    if (!closed) exit 3
    if (!written) { print ""; print "## Outcome"; outcome() }
  }
' "$LOG" > "$TMP" || die "$LOG has no frontmatter block; nothing changed"
mv "$TMP" "$LOG"
printf '%s\n' "$LOG"
