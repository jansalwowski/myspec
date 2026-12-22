#!/usr/bin/env bash
# Regression fixture for the feature-implement orchestration state in
# verify-before-stop.sh (issue #95, R6).
#
# A failing required check must block the stop when the session has no
# implement run, and must only warn (no block decision, a systemMessage
# instead) while its last `implement` event in the session-state file is a
# start under 8h old. A start that is stale, unreadable, future-dated or
# followed by a stop counts for nothing, so a crashed run cannot disable the
# gate for good: session_implement_active in lib/tests/session-event.test.sh.
#
# The state is the session's own: a failing check in a linked task worktree
# the session's subagents edited (armed through the shared session id) warns
# like one in the cwd's checkout, and another session's run does not
# downgrade this one. The start is recorded by mark-code-changed.sh when a
# Bash command runs `session-event.sh implement start`, with the payload's
# session id: the model never sees it.
#
# Usage: verify-before-stop-implement-marker.test.sh [path-to-hook]

set -uo pipefail
# hooks/tests/no-jq-stop-gate.test.sh runs this suite again with jq hidden from the hook.
# shellcheck source=lib/tests/hide-jq.sh
. "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../lib/tests" && pwd)/hide-jq.sh"
hide_jq_from_hooks

HOOK="${1:-$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../verify-before-stop.sh}"
# The hooks find their lib through CLAUDE_PLUGIN_ROOT, as the harness exports it.
export CLAUDE_PLUGIN_ROOT="${CLAUDE_PLUGIN_ROOT:-$(cd "$(dirname "$HOOK")/.." && pwd)}"
MARK="$(cd "$(dirname "$HOOK")" && pwd)/mark-code-changed.sh"
SESSION_EVENT="$(cd "$(dirname "$HOOK")" && pwd)/../lib/session-event.sh"

if [ ! -x "$HOOK" ]; then
  echo "FATAL: hook not executable: $HOOK" >&2
  exit 1
fi

ROOT=$(cd "$(mktemp -d)" && pwd -P)
REPO="$ROOT/checkout"
mkdir -p "$REPO/.claude"
git init -q -b main "$REPO"
git -C "$REPO" config user.email t@t
git -C "$REPO" config user.name t
git -C "$REPO" commit -q --allow-empty -m init
printf '{"checks":[{"name":"always-red","command":"echo boom; exit 1","required":true}]}\n' > "$REPO/.claude/verification.json"
SID="vbs-$$"
STATE="$REPO/.claude/state/sessions"
trap 'rm -rf "$ROOT"' EXIT

PASS=0
FAIL=0
ok()   { PASS=$((PASS + 1)); }
fail() { FAIL=$((FAIL + 1)); printf 'FAIL  %s\n' "$1" >&2; }

wrote() {  # wrote <sid> <root>: a finished subagent's code write in <root>, as mark-code-changed.sh and its SubagentStop record it (R16); with OWN=1 the main session's own write
  if [ "${OWN:-0}" = 1 ]; then
    bash "$SESSION_EVENT" --root "$2" append "$1" write "root=$2" rel=src/a.ts kind=code
    return
  fi
  bash "$SESSION_EVENT" --root "$2" append "$1" write "root=$2" rel=src/a.ts kind=code agent=agent-1
  bash "$SESSION_EVENT" --root "$2" append "$1" agent-stop agent=agent-1
}

expect_skip() {  # expect_skip <output> <desc>: approved, no check run, the barrier note
  if [ "$(printf '%s' "$1" | jq -r '.decision')" != "block" ] \
    && printf '%s' "$1" | jq -e '(.systemMessage | test("barrier suite")) and (.systemMessage | test("always-red") | not)' >/dev/null; then
    ok
  else
    fail "$2 (expected the checks left to the barrier, got: $1)"
  fi
}

run_hook() {  # run_hook -> hook stdout, after a code write in the cwd's checkout
  wrote "$SID" "$REPO"
  printf '{"session_id":"%s","cwd":"%s"}' "$SID" "$REPO" | bash "$HOOK"
}

implement() {  # implement <state> <at> [sid]: an implement event dated <at>
  mkdir -p "$STATE"
  printf 'implement\t%s\tstate=%s\t.\n' "$2" "$1" >> "$STATE/${3:-$SID}.tsv"
}

expect_block() {  # expect_block <output> <desc>
  if [ "$(printf '%s' "$1" | jq -r '.decision')" = "block" ]; then ok; else fail "$2 (expected block, got: $1)"; fi
}

expect_warn() {
  if [ "$(printf '%s' "$1" | jq -r '.decision')" != "block" ] \
    && printf '%s' "$1" | jq -e '.systemMessage | test("always-red")' >/dev/null; then
    ok
  else
    fail "$2 (expected non-blocking warning, got: $1)"
  fi
}

NOW=$(date +%s)
OUT=$(run_hook)
expect_block "$OUT" "no implement run blocks"

implement start "$NOW"
OUT=$(run_hook)
expect_skip "$OUT" "under the marker, a checkout only subagents armed: no check, left to the barrier"
OUT=$(OWN=1 run_hook)
expect_warn "$OUT" "a fresh start downgrades to warning (a write of the session's own)"

# The real path: the skill's command, seen by mark-code-changed.sh, after a
# stop ended the run above.
implement stop "$NOW"
jq -n --arg s "$SID" --arg d "$REPO" \
  '{session_id: $s, tool_name: "Bash", cwd: $d, tool_input: {command: "\"$(git rev-parse --show-toplevel)\"/.claude/lib/session-event.sh implement start"}}' \
  | bash "$MARK" >/dev/null 2>&1
OUT=$(OWN=1 run_hook)
expect_warn "$OUT" "a start recorded by mark-code-changed.sh from the skill's command downgrades"

# --- the state covers the task worktrees the session armed -------------------
rm -rf "$STATE"
printf '.claude/state/\n.claude/worktrees/\n' > "$REPO/.gitignore"
git -C "$REPO" add -A && git -C "$REPO" commit -q -m checks
TASK="$REPO/.claude/worktrees/t1"
git -C "$REPO" worktree add -q -b main--t1 "$TASK"
run_task() {  # run_task: a subagent's code write in the task worktree (OWN=1: the session's own)
  wrote "$SID" "$TASK"
  printf '{"session_id":"%s","cwd":"%s"}' "$SID" "$REPO" | bash "$HOOK"
}

OUT=$(run_task)
expect_block "$OUT" "no implement run: a failure in an armed task worktree blocks"

implement start "$(date +%s)"
OUT=$(run_task)
expect_skip "$OUT" "under the marker, a task worktree only its subagent armed: left to the barrier"
OUT=$(OWN=1 run_task)
expect_warn "$OUT" "the session's start downgrades a failure in a task worktree it wrote in"

implement stop "$(date +%s)"
implement start "$(date +%s)" other-session
OUT=$(run_task)
expect_block "$OUT" "another session's run does not downgrade this session"

printf '%s passed, %s failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
