#!/usr/bin/env bash
# watch-slow-checks.sh
# PostToolUse and PostToolUseFailure hook (Bash matcher): records a check (a
# test, lint or type-check command) that ran for 30 s or longer in the slow
# check ledger (lib/health-watch.sh), and tells the agent that ran it when
# the check is slow again, or much slower than before. The note is
# additionalContext: it states what was measured and a next step, and blocks
# nothing. Each agent of a session gets it once per check
# (docs/health-watch.md).
#
# The time is the payload's duration_ms, which leaves out permission prompts
# and PreToolUse hooks. A payload without it is not recorded, and neither is
# a background command, whose payload reports only its start, nor one Claude
# Code moved to the background at its time limit (backgroundTaskId).
#
# Speed: it runs after every Bash call, so a command under 30 s exits on a
# pattern match, before any process or lib (hook-exec-count.test.sh).
#
# Off: "feedback": { "healthWatch": false } in .myspec.json, or
# MYSPEC_DISABLE_HEALTH_WATCH=1.

[ "${MYSPEC_DISABLE_HEALTH_WATCH:-}" != 1 ] || exit 0
if IFS= read -r -d '' -n 4096 PAYLOAD; then PAYLOAD+=$(cat); fi
# 30000 ms or more. Quotes inside a JSON string are escaped, so command text
# and output cannot match.
DURATION_RE='"duration_ms"[[:space:]]*:[[:space:]]*([3-9][0-9]{4}|[1-9][0-9]{5,9})([^0-9]|$)'
MS=""
if [[ "$PAYLOAD" =~ $DURATION_RE ]]; then
  MS=${BASH_REMATCH[1]}
elif [ -n "${CLAUDE_PLUGIN_ROOT:-}" ]; then
  exit 0
fi

# The same preamble as every non-Stop hook (lib-missing.test.sh).
HOOK_CORE="${CLAUDE_PLUGIN_ROOT:-/nonexistent}/lib/hook-core.sh"
if [ ! -f "$HOOK_CORE" ]; then
  LIB_MISSING="myspec lib missing: hook-core.sh not found under \${CLAUDE_PLUGIN_ROOT}/lib (CLAUDE_PLUGIN_ROOT is ${CLAUDE_PLUGIN_ROOT:-unset}). The hook did not run from the plugin's hooks.json; a copy wired in .claude/settings.json is retired by /myspec:update."
  printf '%s\n' "$LIB_MISSING" >&2
  exit 0
fi
# shellcheck source=lib/hook-core.sh
. "$HOOK_CORE"
# shellcheck source=lib/session-event.sh
. "$HOOK_LIB/session-event.sh"
# shellcheck source=lib/health-watch.sh
. "$HOOK_LIB/health-watch.sh"
json_tool_or_warn

payload_parse "$PAYLOAD" EVENT=.hook_event_name SESSION=.session_id AGENT=.agent_id \
  CWDS="$HOOK_CWDS" COMMAND=.tool_input.command BACKGROUND=.tool_input.run_in_background \
  INTERRUPTED=.is_interrupt ERROR=.error MOVED=.tool_response.backgroundTaskId STDERR=.tool_response.stderr
# shellcheck disable=SC2153 # payload_parse assigned them
[ -n "$COMMAND" ] && [ "$BACKGROUND" != true ] && [ "$INTERRUPTED" != true ] && [ -z "$MOVED" ] || exit 0
hook_repo_root_to ROOT "$CWDS" myspec || exit 0
# shellcheck disable=SC2153 # hook_repo_root_to assigned it
HOME_DIR=$(session_home "$ROOT") || exit 0
session_tracked_at "$HOME_DIR" "$ROOT" || exit 0
DIR=$(first_dir "$CWDS") || DIR=$ROOT
DIR=$(physical_dir "$DIR") || DIR=$ROOT

hw_roots "$ROOT"
# The payload's cwd is where the main session's shell stands after a command
# that succeeded. It is where the command started after a failure, in a
# subagent, and when the shell was put back into the project.
AFTER=""
if [ "$EVENT" = PostToolUse ] && [ -z "$AGENT" ] && [[ "$STDERR" != *"Shell cwd was reset to"* ]]; then AFTER=after; fi
hw_key "$COMMAND" "$DIR" "$AFTER" || exit 0
MASKED=$HW_MASKED
[ "$HW_WAIT" = 0 ] || exit 0
KEY=$HW_CHECK
# The project's own checks first: a command that is one of them, whatever it
# is called, is a check, under the key verify-suite.sh and the stop gate use.
CONFIG_ROOT=$ROOT
[ -f "$ROOT/.claude/verification.json" ] || CONFIG_ROOT=$HOME_DIR
if [ -f "$CONFIG_ROOT/.claude/verification.json" ] && read_setting verification.checks "$CONFIG_ROOT"; then
  # shellcheck source=lib/stop-gate/run.sh
  . "$HOOK_LIB/stop-gate/run.sh"
  CHECKS_JSON=$SETTING ALL=$HW_ALL
  if [ -n "$ALL" ] && parse_checks; then
    for ((i = 0; i < C_COUNT; i++)); do
      check_cwd "$i"
      for c in "${C_CMD[$i]:-}" "${C_DIFF[$i]:-}"; do
        [ -n "$c" ] || continue
        hw_key "$c" "$ROOT${CHECK_CWD:+/$CHECK_CWD}" || continue
        if [ "$HW_ALL" = "$ALL" ]; then KEY=$ALL; break 2; fi
      done
    done
  fi
fi
[ -n "$KEY" ] || exit 0
hw_init "$HOME_DIR" "$ROOT" || exit 0

EXIT=0
if [ "$EVENT" = PostToolUseFailure ]; then
  EXIT=1
  [[ ! "$ERROR" =~ ^Exit\ code\ ([0-9]+) ]] || EXIT=${BASH_REMATCH[1]}
fi
if [ "$EXIT" = 0 ] && [ "$MASKED" = 1 ]; then EXIT=unknown; fi
hw_history "$KEY" "$SESSION" "$AGENT"
hw_record "$ROOT" "$KEY" "$MS" "$EXIT" hook "$SESSION" "$AGENT" 2>/dev/null || exit 0

# One slow run alone may be a busy machine: a note needs a second one, or a
# clear change against earlier runs.
[ "$MS" -ge "$HW_LIMIT_MS" ] && [ "$HW_TOLD" = 0 ] || exit 0
SLOWER=""
if hw_slower "$MS" 30000; then
  hw_duration_to USUAL "$HW_USUAL_MS"
  SLOWER=" Its usual time was $USUAL (median of $HW_COUNTED $HW_BASIS), so this run took $HW_RATIO times as long."
fi
[ "$HW_RUNS" -gt 0 ] || [ -n "$SLOWER" ] || exit 0

hw_duration_to TOOK "$MS"
NOTE="myspec health watch: the check \`$KEY\` took $TOOK."
if [ "$HW_RUNS" -gt 0 ]; then
  hw_duration_to LIMIT "$HW_LIMIT_MS"
  hw_duration_to WAITED $((HW_TOTAL_MS + MS))
  NOTE="$NOTE Earlier slow runs ($LIMIT or longer) in the last 7 days: $HW_RUNS, by $HW_AGENTS agent(s) in $HW_SESSIONS session(s). Total waiting time with this run: $WAITED."
fi
NOTE="$NOTE$SLOWER Every agent that runs this check waits as long. The usual next step is to find which test or setup step is slow (most test runners can print the time per test), and to fix it if that is in the scope of the current task. If it is not, the check and these numbers belong in the report to the controller or the user. Deleting or skipping tests makes a check faster but loses what they verify."
if [ "$HW_OTHER_AGO" -ge 0 ]; then
  NOTE="$NOTE Another agent got this note $((HW_OTHER_AGO / 60)) minute(s) ago and may already be working on it, so look for its change or branch first."
fi
hw_append told "key=$KEY" "session=$SESSION" "agent=$AGENT" 2>/dev/null || exit 0
printf '{"hookSpecificOutput": {"hookEventName": %s, "additionalContext": %s}}\n' "$(json_str "$EVENT")" "$(json_str "$NOTE")"
exit 0
