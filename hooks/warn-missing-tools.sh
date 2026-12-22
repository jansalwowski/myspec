#!/usr/bin/env bash
# warn-missing-tools.sh
# SessionStart hook: when jq (1.6+) or Node.js (18+) is not on PATH or is too
# old, prints one
# systemMessage that names each missing tool, what stops working without it,
# and the command that installs it here (lib/tool-check.sh). Without jq most
# other myspec hooks exit at their first line (with Node.js 18+ the content
# checks, the work-isolation guards and the public-post guard still run,
# #830), so this is the only
# place the user hears about it (#828).
#
# Runs without jq: it reads the payload and builds the reply in bash.
# Warns once per session: SessionStart fires again on resume and compact of
# the same session, and those stay quiet; startup and clear (a new
# conversation) warn. Prints nothing when both tools are there or outside a
# myspec project, and always exits 0.

INPUT=$(cat 2>/dev/null)

# Same preamble as every non-Stop hook (lib-missing.test.sh): without the
# plugin's lib, say so on stderr instead of staying silent.
TOOL_CHECK="${CLAUDE_PLUGIN_ROOT:-/nonexistent}/lib/tool-check.sh"
if [ ! -f "$TOOL_CHECK" ]; then
  LIB_MISSING="myspec lib missing: tool-check.sh not found under \${CLAUDE_PLUGIN_ROOT}/lib (CLAUDE_PLUGIN_ROOT is ${CLAUDE_PLUGIN_ROOT:-unset}). The hook did not run from the plugin's hooks.json; a copy wired in .claude/settings.json is retired by /myspec:update."
  printf '%s\n' "$LIB_MISSING" >&2
  exit 0
fi

# The source values are fixed lowercase words. A quote inside another
# string value is escaped (\"), so this pattern matches only the key.
SRC_RE='"source"[[:space:]]*:[[:space:]]*"([a-z]*)"'
if [[ $INPUT =~ $SRC_RE ]]; then
  case "${BASH_REMATCH[1]}" in
    resume|compact) exit 0 ;;
  esac
fi

DIR="${CLAUDE_PROJECT_DIR:-$PWD}"
TOP=$(git -C "$DIR" rev-parse --show-toplevel 2>/dev/null) || TOP="$DIR"
[ -f "$TOP/.myspec.json" ] || [ -f "$DIR/.myspec.json" ] || exit 0

# shellcheck source=lib/tool-check.sh
. "$TOOL_CHECK"
NOTES=$(tool_missing_notes) || exit 0

# JSON string escaping for the reply, kept local: the text is ours, so only
# backslash, double quote, the newlines between notes and tab or CR, in case
# the wording ever holds one, need it.
json_escape() {
  local s="$1"
  s=${s//\\/\\\\}
  s=${s//\"/\\\"}
  s=${s//$'\n'/\\n}
  s=${s//$'\r'/\\r}
  s=${s//$'\t'/\\t}
  printf '%s' "$s"
}

printf '{"systemMessage":"%s"}\n' "$(json_escape "myspec: tools missing
$NOTES")"
exit 0
