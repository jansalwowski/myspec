#!/usr/bin/env bash
# verify-before-stop.sh
# Stop and SubagentStop hook: runs the checks in .claude/verification.json before the agent
# completes, in each checkout of this repository where the session wrote code
# since the last run. Prints {"decision": "block", "reason": ...} on a
# failure, else {"decision": "approve"} (with a systemMessage when something
# was skipped or only warns). Requirements behind each rule: docs/stop-gate.md
# in the plugin repository.
#
# The work is in lib/stop-gate/, one module per part, each with its own
# function tests (lib/tests/stop-gate-*.test.sh):
#   arm.sh        which checkouts are armed, and what the session wrote there
#   provision.sh  the provision-record comparison in a linked worktree (R8)
#   run.sh        loading checks, paths/cwd/runIn verdicts, the capped runner
#   attribute.sh  whether a checkout's failures block or warn (R4, R6)
#   report.sh     the conformance gates and the decision
#   content.sh    the content checks over the session's Bash writes (R14)
# This file parses the payload, guards re-entry and calls them in order.

set -euo pipefail

# A check the gate runs gets MYSPEC_STOP_HOOK_ACTIVE=1 (stop-gate/run.sh). A
# check that starts a nested Claude Code session (claude -p, an eval runner,
# an LLM judge) reaches this hook again from inside the gate. Approve at
# once: otherwise the inner session runs the conformance gates and, when it
# wrote code, its own checks, which can start claude again (R10).
if [ -n "${MYSPEC_STOP_HOOK_ACTIVE:-}" ]; then
  echo '{"decision": "approve", "reason": "nested session inside a stop-gate check (MYSPEC_STOP_HOOK_ACTIVE): the outer gate verifies"}'
  exit 0
fi

# Every gate below reads JSON, so without jq there is nothing to verify with.
approve() {
  echo '{"decision": "approve"}'
  exit 0
}
command -v jq >/dev/null 2>&1 || approve
PAYLOAD=$(cat)

# The libs are the plugin's lib/, reached through CLAUDE_PLUGIN_ROOT, which
# the harness exports to a hook declared in the plugin's hooks.json. A missing
# one means the hook did not run from the plugin (a stale project copy, or a
# hand-wired command): block once and say so, rather than guess at the
# checks. The continuation after that block approves (R10).
HOOK_CORE="${CLAUDE_PLUGIN_ROOT:-/nonexistent}/lib/hook-core.sh"
LIB_DIR=${HOOK_CORE%/*}
MISSING=""
for f in hook-core.sh session-event.sh glob-regex.sh myspec-config.sh myspec-config.schema.json \
    markdown-section-check.sh content-checks.sh dep-dir.sh stop-gate/arm.sh stop-gate/provision.sh stop-gate/run.sh \
    stop-gate/stamp.sh stop-gate/attribute.sh stop-gate/report.sh stop-gate/content.sh; do
  [ -f "$LIB_DIR/$f" ] || MISSING="${MISSING:+$MISSING, }$f"
done
if [ -n "$MISSING" ]; then
  [ "$(printf '%s' "$PAYLOAD" | jq -r '.stop_hook_active // false' 2>/dev/null)" != "true" ] || approve
  jq -nc --arg r "myspec lib missing: the stop gate needs $MISSING under \${CLAUDE_PLUGIN_ROOT}/lib (${CLAUDE_PLUGIN_ROOT:-unset}), so no check ran. The hook runs from the plugin's hooks.json since 3.0; a copy wired in .claude/settings.json is retired by /myspec:update." '{decision: "block", reason: $r}'
  exit 0
fi
# shellcheck source=lib/hook-core.sh
. "$HOOK_CORE"
# shellcheck source=lib/session-event.sh
. "$HOOK_LIB/session-event.sh"
# shellcheck source=lib/stop-gate/arm.sh
. "$HOOK_LIB/stop-gate/arm.sh"
# shellcheck source=lib/stop-gate/provision.sh
. "$HOOK_LIB/stop-gate/provision.sh"
# shellcheck source=lib/stop-gate/run.sh
. "$HOOK_LIB/stop-gate/run.sh"
# shellcheck source=lib/stop-gate/stamp.sh
. "$HOOK_LIB/stop-gate/stamp.sh"
# shellcheck source=lib/stop-gate/attribute.sh
. "$HOOK_LIB/stop-gate/attribute.sh"
# shellcheck source=lib/stop-gate/report.sh
. "$HOOK_LIB/stop-gate/report.sh"
# shellcheck source=lib/content-checks.sh
. "$HOOK_LIB/content-checks.sh"
# shellcheck source=lib/stop-gate/content.sh
. "$HOOK_LIB/stop-gate/content.sh"

# The gate-wide budget (R13) starts here.
gate_budget_init
payload_parse "$PAYLOAD" STOP_HOOK_ACTIVE=.stop_hook_active SESSION_ID=.session_id \
  HOOK_EVENT=.hook_event_name AGENT_ID='.agent_id | strings' CWDS="$HOOK_CWDS"
# The same sanitizing as mark-code-changed.sh, so the id matches its writes.
AGENT_ID=${AGENT_ID//[!A-Za-z0-9._:-]/}

# The same hook is the SubagentStop gate (R16): the payload's agent_id names
# the subagent, and only the checkouts it wrote in are verified. A harness
# that sends no agent_id there gives nothing to scope by: an agent-less
# `agent-stop` hands every subagent's writes to the parent's stop. Once the
# repository is known, every way out of a subagent's run that does not block
# records its `agent-stop` event (agent_stopped, EXIT trap), the
# continuation (R10) included.
if [ "$HOOK_EVENT" = SubagentStop ] && [ -z "$AGENT_ID" ]; then
  if [ -n "$SESSION_ID" ] && REPO_ROOT=$(hook_repo_root "$CWDS" myspec); then
    arm_init "$REPO_ROOT"
    session_append "$STATE_HOME" "$SESSION_ID" '{"t":"agent-stop"}' || true
  fi
  approve
fi
if [ -n "$AGENT_ID" ]; then
  REPO_ROOT=$(hook_repo_root "$CWDS" myspec) || approve
  arm_init "$REPO_ROOT"
  trap 'agent_stopped' EXIT
fi

# Prevent infinite loop on re-entry (R10): the harness sends
# stop_hook_active in the payload on the continuation after a prior block.
[ "$STOP_HOOK_ACTIVE" != "true" ] || approve

if [ -z "$AGENT_ID" ]; then
  REPO_ROOT=$(hook_repo_root "$CWDS" myspec) || approve
  # The conformance and content gates are the session's, not one subagent's:
  # the main session's stop runs them over everything the session wrote.
  conformance_gates "$REPO_ROOT"

  # The content gates (R14) run before the checks, in any tracked project: a
  # Bash write that leaked a path or skipped a tech-spec's reuse audit blocks
  # whether or not the project has verification.json checks.
  arm_init "$REPO_ROOT"
  content_gates
fi

CONFIG_FILE="$REPO_ROOT/.claude/verification.json"
[ -f "$CONFIG_FILE" ] || approve

armed_roots
# No code written in this repository since the last run: nothing to verify.
[ "${#VERIFY_ROOTS[@]}" -gt 0 ] || approve
provision_check "${VERIFY_ROOTS[@]}"

# While feature-implement orchestrates (R6), a subagent's stop runs no check
# (R16): its result could only warn, and the controller runs the whole suite
# at the phase barrier. The provision block above still applies (R8 is never
# downgraded). The subagent's writes stay armed (agent_stopped records its
# `agent-stop`), so the parent's stop verifies them, or reuses the
# controller's run of them (R17).
if [ -n "$AGENT_ID" ]; then
  implement_state
  [ "$IMPLEMENT_ACTIVE" -eq 0 ] || approve
fi

run_init
UNRUN_ROOTS=()
# finish_run records `verified` only once report_decision printed a decision
# (GATE_DECIDED): an abort before that leaves every checkout armed.
trap 'checkout_unlock; finish_run; run_cleanup_files; agent_stopped' EXIT
implement_state
attribute_init
for root in "${VERIFY_ROOTS[@]}"; do
  arm_root "$root"
  attribute_begin
  config="$root/.claude/verification.json"
  [ -f "$config" ] || config="$CONFIG_FILE"
  failed_from=${#FAILED_CWDS[@]}
  # One run of the checks at a time per checkout (R16: overlapping stops).
  checkout_lock "$root"
  # While feature-implement runs (R6), a checkout only subagents armed (task
  # worktrees, implementer writes) waits for the controller's barrier suite:
  # running every check there at each controller turn end would repeat it.
  # It stays armed (UNRUN_ROOTS), so the stop after completion verifies it,
  # or reuses the barrier's run (R17).
  if [ -z "$AGENT_ID" ] && [ "$IMPLEMENT_ACTIVE" -eq 1 ] && ! own_armed "$root"; then
    UNRUN_ROOTS+=("$root")
    SCOPE_NOTES+=("Checks not run${ROOT_LABEL}: only subagents wrote code here while feature-implement runs; they wait for the controller's barrier suite, and the checkout stays armed.")
  # A lib/verify-suite.sh run still going in this checkout: running the
  # checks beside it would collide on build output, ports and test data,
  # and waiting for it could spend the whole budget. No check runs, and the
  # checkout stays armed (UNRUN_ROOTS). When that run read the tree after
  # this session's last code write there, its result covers the next stop
  # (R17): approve with a note, since the skills wait for it. Otherwise (it
  # started before that write, or its start or the session file cannot be
  # read) block, a warning during feature-implement (R6).
  elif suite_running "$root"; then
    UNRUN_ROOTS+=("$root")
    if suite_start=$(suite_started "$root") && stamp_session_facts \
        && printf '%s' "$STAMP_FACTS" | jq -e --argjson s "$suite_start" '.last < $s' >/dev/null 2>&1; then
      SCOPE_NOTES+=("Checks not run${ROOT_LABEL}: lib/verify-suite.sh is running in $root and read the tree after this session's last code write there; its result covers the next stop, and the checkout stays armed.")
    else
      UNVERIFIABLE_CHECKS+=("every check${ROOT_LABEL}")
      FAILED_OUTPUT+=("[checks not run: lib/verify-suite.sh is running in $root] It started before this session's last code write there (or its start could not be read), so its result does not cover that write, and running the checks beside it would collide with its run. This is not a test failure. Wait for that run to finish, then run lib/verify-suite.sh again, or end the turn and let the next stop run the checks.")
    fi
  # A lib/verify-suite.sh run that passed every required check on this tree
  # after this session's last code write here stands for this run (R17).
  elif stamp_covers "$config"; then
    SCOPE_NOTES+=("$STAMP_NOTE")
  else
    run_checks "$config"
  fi
  checkout_unlock
  deps_note "$root" "$failed_from"
  attribute_root
done
rm -f "$CAP_SENTINEL"
report_decision
