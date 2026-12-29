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
# hooks/tests/no-jq-stop-gate.test.sh runs this suite again with jq hidden from the hook.
# shellcheck source=lib/tests/hide-jq.sh
. "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../lib/tests" && pwd)/hide-jq.sh"
hide_jq_from_hooks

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
  bash "$SESSION_EVENT" --root "$2" append "$1" write "root=$2" rel=src/edited.ts kind=code ${3:+"agent=$3"}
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

# --- the same, through mark-code-changed.sh: a resumed subagent's repeated
# write is recorded (its seen-skip resets at its agent-stop) ------------------
S=sub-1d2-$$
mcc() {
  jq -nc --arg s "$S" --arg d "$WT" --arg f "$WT/src/edited.ts" --arg a "$1" \
    '{session_id: $s, hook_event_name: "PostToolUse", tool_name: "Write", cwd: $d, tool_input: {file_path: $f}, agent_id: $a}' \
    | bash "$CLAUDE_PLUGIN_ROOT/hooks/mark-code-changed.sh" >/dev/null 2>&1
}
mkdir -p "$WT/src" && printf 'x\n' > "$WT/src/edited.ts"
mcc r2
stop "$S" "$WT" r2 true >/dev/null
mcc r2
expect 2 "$(events "$S" | grep -c '"write"')" "mark-code-changed: a resumed subagent's repeated write is recorded"
out=$(stop "$S" "$MAIN")
expect 0 "$(events "$S" | grep -c '"verified"')" "parent stop: a resumed subagent's checkout is skipped (through mark-code-changed)"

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

# --- a SubagentStop without agent_id hands subagent writes to the parent -------
S=sub-5-$$
write "$S" "$WT" n1
jq -nc --arg s "$S" --arg c "$WT" '{session_id: $s, cwd: $c, hook_event_name: "SubagentStop"}' | bash "$HOOK" >/dev/null 2>&1
expect 1 "$(events "$S" | grep -c '"agent-stop"')" "SubagentStop without agent_id: records an agent-less agent-stop"
out=$(stop "$S" "$MAIN")
expect block "$(printf '%s' "$out" | jq -r .decision)" "parent stop: after an agent-less SubagentStop, subagent writes are verified"

# --- a subagent idle past the limit counts as stopped (killed, interrupted) ----
S=sub-6-$$
write "$S" "$WT" k1
out=$(MYSPEC_GATE_AGENT_IDLE_SECONDS=0 stop "$S" "$MAIN")
expect approve "$(printf '%s' "$out" | jq -r .decision)" "parent stop: idle limit off, a running subagent is skipped"
# Backdate the write: the subagent ended without its SubagentStop.
f=$(find "$ROOT" -name "$S.tsv" | head -1)
awk 'BEGIN { FS = OFS = "\t" } $1 == "write" { $2 -= 4000 } { print }' "$f" > "$f.tmp" && mv "$f.tmp" "$f"
out=$(stop "$S" "$MAIN")
expect block "$(printf '%s' "$out" | jq -r .decision)" "parent stop: a subagent idle past the limit is verified"

# --- a run that only warned leaves the checkout to the parent ------------------
# The parent wrote b.ts; subagent w1's change breaks a check naming b.ts. At
# w1's stop b.ts is not its file, so the failure warns; the parent's stop,
# which knows b.ts as the session's, must still block.
S=sub-7-$$
ATT="$ROOT/att"
git -C "$MAIN" worktree add -q -b att "$ATT" HEAD
printf '{"checks":[{"name":"b.ts check","command":"if [ -f .red ]; then echo \\"error in b.ts\\"; exit 1; fi","required":true}]}\n' > "$ATT/.claude/verification.json"
printf 'x\n' > "$ATT/b.ts"
bash "$SESSION_EVENT" --root "$ATT" append "$S" write "root=$ATT" rel=b.ts kind=code
bash "$SESSION_EVENT" --root "$ATT" append "$S" verified "root=$ATT"
touch "$ATT/.red"
bash "$SESSION_EVENT" --root "$ATT" append "$S" write "root=$ATT" rel=app.ts kind=code agent=w1
out=$(stop "$S" "$ATT" w1)
expect approve "$(printf '%s' "$out" | jq -r .decision)" "subagent stop: a failure naming another writer's file warns"
expect 0 "$(events "$S" | grep '"verified"' | grep -c '"agent":"w1"')" "subagent warn: records no verified"
out=$(stop "$S" "$ATT")
expect block "$(printf '%s' "$out" | jq -r .decision)" "parent stop: verifies the warned checkout with the whole session's files"

# --- a held lock from a live gate makes a stop wait; a dead holder's is taken --
S=sub-8-$$
write "$S" "$GREEN" l1
LOCKS="$(dirname "$(bash -c ". '$CLAUDE_PLUGIN_ROOT/lib/session-event.sh'; session_dir '$MAIN'")")/locks"
L="$LOCKS/verify-$(printf '%s' "$GREEN" | cksum | cut -d' ' -f1)"
mkdir -p "$L" && printf '999999\n' > "$L/pid"
out=$(stop "$S" "$GREEN" l1)
expect approve "$(printf '%s' "$out" | jq -r .decision)" "lock: a dead holder's lock is taken over"
expect 0 "$( [ -e "$L" ] && echo 1 || echo 0)" "lock: released after the run"
write "$S" "$GREEN" l2
mkdir -p "$L" && printf '%s\n' "$$" > "$L/pid"
out=$(MYSPEC_GATE_BUDGET_SECONDS=8 stop "$S" "$GREEN" l2)
expect block "$(printf '%s' "$out" | jq -r .decision)" "lock: a live holder past the budget leaves the checks not run"
expect_in "not run" "$(printf '%s' "$out" | jq -r .reason)" "lock: names the checks not run"
rm -rf "$L"

printf 'verify-before-stop-subagent: %d passed, %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
