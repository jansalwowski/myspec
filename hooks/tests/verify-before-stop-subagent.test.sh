#!/usr/bin/env bash
# End-to-end fixture for the SubagentStop gate (docs/stop-gate.md R16).
#
# Subagents share their parent's session id, so their writes land in the
# parent's state file. A running subagent's checkout is verified by its own
# gate at SubagentStop, not at every stop of the parent: the parent verifies
# its own writes and those of subagents that have stopped.
#
# Usage: verify-before-stop-subagent.test.sh [path-to-hook]

set -uo pipefail

HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
HOOK="${1:-$HERE/../verify-before-stop.sh}"
export CLAUDE_PLUGIN_ROOT="${CLAUDE_PLUGIN_ROOT:-$(cd "$(dirname "$HOOK")/.." && pwd)}"
SESSION_EVENT="$CLAUDE_PLUGIN_ROOT/lib/session-event.sh"

ROOT=$(cd "$(mktemp -d)" && pwd -P)
trap 'rm -rf "$ROOT"' EXIT

PASS=0
FAIL=0
ok()   { PASS=$((PASS + 1)); }
fail() { FAIL=$((FAIL + 1)); printf 'FAIL  %s\n' "$1" >&2; }
expect() {  # expect <want> <got> <desc>
  if [ "$1" = "$2" ]; then ok; else fail "$3 (want $1, got $2)"; fi
}
expect_in() {  # expect_in <needle> <haystack> <desc>
  case "$2" in *"$1"*) ok ;; *) fail "$3 (no '$1' in: $2)" ;; esac
}
expect_out() {  # expect_out <needle> <haystack> <desc>
  case "$2" in *"$1"*) fail "$3 ('$1' in: $2)" ;; *) ok ;; esac
}

# One check, red in a checkout holding a .red file.
MAIN="$ROOT/main"
mkdir -p "$MAIN/.claude"
git init -q -b main "$MAIN"
git -C "$MAIN" config user.email t@t
git -C "$MAIN" config user.name t
printf '{"checks":[{"name":"green unless .red","command":"test ! -f .red","required":true}]}\n' > "$MAIN/.claude/verification.json"
printf '.red\n.claude/state/\n' > "$MAIN/.gitignore"
git -C "$MAIN" add -A
git -C "$MAIN" commit -q -m init
WT="$ROOT/wt"
git -C "$MAIN" worktree add -q -b agent-work "$WT" main
touch "$WT/.red"

# write <sid> <root> [agent]: a code write, recorded as mark-code-changed.sh does.
write() {
  bash "$SESSION_EVENT" --root "$2" append "$1" "$(jq -nc --arg r "$2" --arg a "${3:-}" \
    '{t: "write", root: $r, rel: "src/edited.ts", kind: "code"} + (if $a == "" then {} else {agent: $a} end)')"
}
# stop <sid> <cwd> [agent] [stop_hook_active] -> the hook's JSON output
stop() {
  jq -nc --arg s "$1" --arg c "$2" --arg a "${3:-}" --argjson act "${4:-false}" \
    '{session_id: $s, cwd: $c, stop_hook_active: $act}
     + (if $a == "" then {hook_event_name: "Stop"} else {hook_event_name: "SubagentStop", agent_id: $a, agent_type: "general-purpose"} end)' \
    | bash "$HOOK" 2>/dev/null
}
events() { bash "$SESSION_EVENT" --root "$MAIN" events "$1"; }

# --- a running subagent's checkout is not the parent's to verify ----------------
S=sub-1-$$
write "$S" "$WT" a1
out=$(stop "$S" "$MAIN")
expect approve "$(printf '%s' "$out" | jq -r .decision)" "parent stop: a checkout only a running subagent wrote in is skipped"
expect 0 "$(events "$S" | grep -c '"verified"')" "parent stop: nothing verified"

# --- the subagent's own stop verifies it, and blocks on its red ---------------
out=$(stop "$S" "$WT" a1)
expect block "$(printf '%s' "$out" | jq -r .decision)" "subagent stop: its own checkout's red check blocks it"
expect_in "green unless .red" "$(printf '%s' "$out" | jq -r .reason)" "subagent stop: names the check"
expect 0 "$(events "$S" | grep -c '"verified"')" "subagent block: records no verified, the checkout stays armed"
expect 0 "$(events "$S" | grep -c '"agent-stop"')" "subagent block: records no agent-stop, it keeps working"
out=$(stop "$S" "$MAIN")
expect approve "$(printf '%s' "$out" | jq -r .decision)" "parent stop: a blocked subagent still working is skipped"
# The subagent answers without fixing it: its continuation is approved (R10)
# and its red falls to the parent.
out=$(stop "$S" "$WT" a1 true)
expect approve "$(printf '%s' "$out" | jq -r .decision)" "subagent continuation: approved"
expect 1 "$(events "$S" | grep -c '"agent-stop"')" "subagent continuation: records agent-stop"
out=$(stop "$S" "$MAIN")
expect block "$(printf '%s' "$out" | jq -r .decision)" "parent stop: a red the subagent stopped on reaches the parent"

# --- a green subagent stop disarms its writes -----------------------------------
S=sub-1b-$$
GREEN="$ROOT/green"
git -C "$MAIN" worktree add -q -b green "$GREEN" HEAD
write "$S" "$GREEN" g1
out=$(stop "$S" "$GREEN" g1)
expect approve "$(printf '%s' "$out" | jq -r .decision)" "subagent stop: green passes"
expect 1 "$(events "$S" | grep '"verified"' | grep -c '"agent":"g1"')" "subagent pass: records verified with its agent id"
expect 1 "$(events "$S" | grep -c '"agent-stop"')" "subagent pass: records agent-stop"
stop "$S" "$MAIN" >/dev/null
expect 0 "$(events "$S" | grep '"verified"' | grep -vc '"agent"')" "parent stop: nothing left for it to verify"

# --- parallel subagents in one checkout: one's pass does not disarm the other --
S=sub-1c-$$
write "$S" "$GREEN" p1
write "$S" "$GREEN" p2
stop "$S" "$GREEN" p1 >/dev/null
stop "$S" "$GREEN" p2 >/dev/null
expect 2 "$(events "$S" | grep -c '"verified"')" "parallel subagents: each one's stop verifies its own writes"

# --- a subagent resumed after its stop is running again ------------------------
S=sub-1d-$$
write "$S" "$WT" r1
stop "$S" "$WT" r1 true >/dev/null
write "$S" "$WT" r1
out=$(stop "$S" "$MAIN")
expect approve "$(printf '%s' "$out" | jq -r .decision)" "parent stop: a resumed subagent's checkout is its own again"
expect 0 "$(events "$S" | grep -c '"verified"')" "parent stop: the resumed subagent's checkout is not verified"

# --- the agent id is sanitized as mark-code-changed.sh records it -------------
S=sub-1e-$$
write "$S" "$WT" agent01ab
out=$(stop "$S" "$WT" 'agent 01ab')
expect block "$(printf '%s' "$out" | jq -r .decision)" "subagent stop: an id with characters mark-code-changed strips still finds its writes"

# --- a SubagentStop without agent_id verifies nothing ---------------------------
S=sub-1f-$$
write "$S" "$MAIN"
out=$(jq -nc --arg s "$S" --arg c "$MAIN" '{session_id: $s, cwd: $c, hook_event_name: "SubagentStop"}' | bash "$HOOK" 2>/dev/null)
expect approve "$(printf '%s' "$out" | jq -r .decision)" "SubagentStop without agent_id: approved"
expect 0 "$(events "$S" | grep -c '"verified"')" "SubagentStop without agent_id: nothing verified"

# --- what a stopped subagent left armed falls to the parent -------------------
S=sub-2-$$
write "$S" "$WT" a2
out=$(stop "$S" "$WT" a2 true)
expect approve "$(printf '%s' "$out" | jq -r .decision)" "subagent continuation (R10): approved"
expect 0 "$(events "$S" | grep -c '"verified"')" "subagent continuation: nothing verified"
expect 1 "$(events "$S" | grep -c '"agent-stop"')" "subagent continuation: still records agent-stop"
out=$(stop "$S" "$MAIN")
expect block "$(printf '%s' "$out" | jq -r .decision)" "parent stop: a stopped subagent's armed checkout is verified"
expect_in "[in $WT]" "$(printf '%s' "$out" | jq -r .reason)" "parent stop: names the subagent's checkout"

# --- a subagent verifies only its own checkouts --------------------------------
S=sub-3-$$
write "$S" "$MAIN"
write "$S" "$WT" a3
out=$(stop "$S" "$MAIN" a4)
expect approve "$(printf '%s' "$out" | jq -r .decision)" "subagent stop: another agent's and the parent's writes are not its own"
expect 0 "$(events "$S" | grep -c '"verified"')" "subagent stop with no writes: nothing verified"
out=$(stop "$S" "$MAIN")
expect approve "$(printf '%s' "$out" | jq -r .decision)" "parent stop: its own checkout is green; the running subagent's is skipped"
expect 1 "$(events "$S" | grep -c '"verified"')" "parent stop: verified only its own checkout"
expect_out "$WT" "$(events "$S" | grep '"verified"')" "parent stop: the running subagent's checkout is not verified"

# --- a parent write in the subagent's checkout arms it for the parent ----------
S=sub-4-$$
write "$S" "$WT" a5
write "$S" "$WT"
out=$(stop "$S" "$MAIN")
expect block "$(printf '%s' "$out" | jq -r .decision)" "parent stop: a checkout the parent wrote in is verified, subagent writes there or not"

printf 'verify-before-stop-subagent: %d passed, %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
