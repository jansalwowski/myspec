#!/usr/bin/env bash
# Regression fixture for friction-scan/scan.mjs.
#
# The scan is only useful if a row means something, so two things have to
# hold: a repeated pattern is reported with the right owner, and nothing
# expected or merely quoted is reported. One isolation prompt per session is
# the hook working; a report that mentions a hook error is not the error.
# Each exclusion below sits next to a positive control.
#
# The last block pins the signature table to the hook sources: renaming a
# hook's block message without updating HOOK_SIGNATURES fails here.
#
# Usage: friction-scan.test.sh [path-to-script]

set -uo pipefail

HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
SCRIPT="${1:-$HERE/../friction-scan/scan.mjs}"
HOOKS_DIR="$HERE/../../hooks"
[ -f "$SCRIPT" ] || { echo "FATAL: script not found: $SCRIPT" >&2; exit 1; }

ROOT=$(cd "$(mktemp -d)" && pwd -P)
PROJECTS="$ROOT/projects"
WORK="$ROOT/work"
trap 'rm -rf "$ROOT"' EXIT
mkdir -p "$PROJECTS/-enc-proj" "$WORK"
unset MYSPEC_DISABLE_FRICTION_REPORT
# The hooks of whoever runs this must not name anything here.
export CLAUDE_CONFIG_DIR="$ROOT/config"

# shellcheck source=lib/tests/fewer-starts.sh
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/fewer-starts.sh"
grep() { tgrep "$@"; }

PASS=0
FAIL=0
ok()   { PASS=$((PASS + 1)); }
fail() { FAIL=$((FAIL + 1)); printf 'FAIL  %s\n' "$1" >&2; }
expect_line()    { if grep -Eq -- "$1" <<<"$OUTPUT"; then ok; else fail "$2 (no line matching: $1)"; fi; }
expect_no_line() { if grep -Eq -- "$1" <<<"$OUTPUT"; then fail "$2 (unexpected line matching: $1)"; else ok; fi; }
expect_empty()   { if [ -z "$OUTPUT" ]; then ok; else fail "$1 (output not empty: $(head -c 200 <<<"$OUTPUT"))"; fi; }
expect_exit()    { if [ "$STATUS" -eq "$1" ]; then ok; else fail "$2 (exit $STATUS, want $1)"; fi; }
run() { OUTPUT=$(cd "$WORK" && node "$SCRIPT" --projects-dir="$PROJECTS" "$@" 2>&1); STATUS=$?; [ -z "${DEBUG:-}" ] || printf "%s\n" "$OUTPUT" >&2; }

# ── entry builders (one JSON object per line, the transcript shape) ──

# js <text>: the text as a JSON string; jsl adds a newline to it first
js()  { local j; json_enc j "$1"; printf '%s' "$j"; }
jsl() { js "$1"$'\n'; }
N=0
stamp() { N=$((N + 1)); printf '2026-09-27T10:%02d:%02d.000Z' $((N / 60 % 60)) $((N % 60)); }
prompt()    { printf '{"type":"user","timestamp":"%s","message":{"role":"user","content":%s}}\n' "$(stamp)" "$(jsl "$1")"; }
say()       { printf '{"type":"assistant","timestamp":"%s","message":{"role":"assistant","content":[{"type":"text","text":%s}]}}\n' "$(stamp)" "$(jsl "$1")"; }
tool_use()  { printf '{"type":"assistant","timestamp":"%s","message":{"role":"assistant","content":[{"type":"tool_use","id":"%s","name":"%s","input":{}}]}}\n' "$(stamp)" "$1" "$2"; }
tool_err()  { printf '{"type":"user","timestamp":"%s","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"%s","is_error":true,"content":%s}]}}\n' "$(stamp)" "$1" "$(jsl "$2")"; }
# hook_block <hookName> <command> <reason>  (object shape, current versions)
hook_block() { printf '{"type":"attachment","timestamp":"%s","attachment":{"type":"hook_blocking_error","hookName":"%s","hookEvent":"%s","blockingError":{"blockingError":%s,"command":%s}}}\n' "$(stamp)" "$1" "${1%%:*}" "$(jsl "$3")" "$(js "$2")"; }
# tool_use_on <id> <tool> <file_path>
tool_use_on() { printf '{"type":"assistant","timestamp":"%s","message":{"role":"assistant","content":[{"type":"tool_use","id":"%s","name":"%s","input":{"file_path":"%s"}}]}}\n' "$(stamp)" "$1" "$2" "$3"; }
# hook_block_str: hook_block, with blockingError as a JSON-encoded string
hook_block_str() { local inner; inner=$(jq -cn --arg r "$3" --arg c "$2" '{blockingError:$r,command:$c}'); printf '{"type":"attachment","timestamp":"%s","attachment":{"type":"hook_blocking_error","hookName":"%s","blockingError":%s}}\n' "$(stamp)" "$1" "$(jsl "$inner")"; }
hook_err()  { printf '{"type":"attachment","timestamp":"%s","attachment":{"type":"hook_non_blocking_error","hookName":"%s","command":%s,"exitCode":%s,"stderr":%s}}\n' "$(stamp)" "$1" "$(js "$2")" "$3" "$(js "${4:-}")"; }

session() { printf '%s' "$PROJECTS/-enc-proj/$1.jsonl"; }
subagent() { mkdir -p "$PROJECTS/-enc-proj/$1/subagents"; printf '%s' "$PROJECTS/-enc-proj/$1/subagents/agent-$2.jsonl"; }
meta() { printf '{"agentType":"general-purpose","description":"%s"}\n' "$3" > "$PROJECTS/-enc-proj/$1/subagents/agent-$2.meta.json"; }

ISO='BLOCKED: no work-isolation decision recorded for this session.'

# ── 1. a single isolation prompt is the hook working: nothing reported ──
S=s1-single-block
{
  prompt 'fix the bug'
  tool_use t1 Write
  tool_err t1 "PreToolUse:Write hook error: $ISO"
  say 'Asked where to work; continuing.'
} > "$(session $S)"
run --session=$S
expect_exit 0 "single block: exit 0"
expect_empty "single block: text mode prints nothing"

# ── 2. the same prompt three times is friction, owned by myspec ──
S=s2-repeated-block
{
  prompt 'fix the bug'
  for i in 1 2 3; do tool_use "t$i" Edit; tool_err "t$i" "<tool_use_error>PreToolUse:Edit hook error: $ISO</tool_use_error>"; done
} > "$(session $S)"
run --session=$S
expect_line '^\| [0-9]+ \| hook block: isolation-undecided \| myspec \| 3 \| hooks/require-isolation-decision.sh' "repeated isolation block: myspec row"
expect_line 'look framework-side' "repeated isolation block: framework-side footer"

# ── 3. Stop and PostToolUse blocks from attachments, both value shapes ──
S=s3-attachments
{
  prompt 'wrap up'
  # shellcheck disable=SC2016 # literal text, not an expansion
  for i in 1 2; do hook_block Stop '"${CLAUDE_PLUGIN_ROOT}/hooks/verify-before-stop.sh"' 'Memory conformance check failed for changes under .ai/memory. Fix these'; done
  hook_block_str Stop '.claude/hooks/verify-before-stop.sh' 'Memory conformance check failed for changes under .ai/memory. Fix these'
  for i in 1 2 3; do hook_block PostToolUse:Write '.claude/hooks/verify-before-stop.sh' 'Verification did not pass (test). Fix failures'; done
  for i in 1 2 3; do hook_block PostToolUse:Edit '.claude/hooks/validate-frontmatter.sh' 'Some new message the table does not know'; done
  for i in 1 2 3; do hook_block PostToolUse:Edit '.claude/hooks/lint-on-save.sh' 'lint found 2 problems'; done
} > "$(session $S)"
run --session=$S
expect_line '^\| [0-9]+ \| hook block: memory-conformance \| myspec \| 3 \|' "attachment blocks: both shapes counted together"
expect_line '^\| [0-9]+ \| hook block: project-verification \| project \| 3 \|' "verification failures: project"
expect_line '^\| [0-9]+ \| hook block: validate-frontmatter.sh \| unknown \| 3 \| hooks/validate-frontmatter.sh' "unknown message from a myspec hook: unknown, not guessed"
expect_line '^\| [0-9]+ \| hook block: lint-on-save.sh \| project \| 3 \|' "the project's own hook: project"

# ── 3b. a label in place of the command (#569): Claude Code may write
# `<type> hook` or `<type> hook <n>` there, not the script that ran ──
S=s3b-hook-labels
{
  prompt 'edit'
  hook_block PostToolUse:Edit 'command hook 1' 'ESLint errors in src/a.ts'
  hook_block PostToolUse:Edit 'command hook 2' 'ESLint errors in src/b.ts'
  hook_block PostToolUse:Edit 'command hook' 'ESLint errors in src/c.ts'
  hook_err Stop 'command hook 3' 1 'settings reader failed'
  hook_err PreToolUse:Bash 'command hook 2' 127 '/bin/sh: .claude/hooks/gone.sh: No such file or directory'
  hook_err Stop 'command hook 1' 1 'another failure'
  # A label in the inner record does not hide the real command outside it.
  printf '{"type":"attachment","timestamp":"%s","attachment":{"type":"hook_blocking_error","hookName":"PostToolUse:Write","command":".claude/hooks/lint-x.sh","blockingError":{"blockingError":"lint x failed","command":"command hook 1"}}}\n' "$(stamp)"
} > "$(session $S)"
run --session=$S
expect_line '^\| [0-9]+ \| hook block: PostToolUse:Edit \| unknown \| 3 \|' "a label falls back to the hook event, owner unknown"
expect_no_line 'hook block: command' "a label is not taken for a script named command"
expect_line '^\| [0-9]+ \| hook failed \(exit 1\): Stop \| unknown \|' "a hook-error label falls back to the hook event, owner unknown"
expect_no_line 'a command the hook calls is missing' "a label with exit 127 claims no cause"
expect_line 'another failure' "different label errors on one event stay apart"
OUTPUT=$(node --input-type=module -e "
  import { extractEvents } from '$SCRIPT'
  import { readFileSync } from 'node:fs'
  const entries = readFileSync('$(session $S)', 'utf8').trim().split('\\n').map((l) => JSON.parse(l))
  console.log(extractEvents(entries, 's').filter((e) => e.hookName === 'PostToolUse:Write').map((e) => e.command).join())
" 2>&1)
[ "$OUTPUT" = .claude/hooks/lint-x.sh ] && ok || fail "an inner label falls back to the outer command (got: $OUTPUT)"
OUTPUT=$(node --input-type=module -e "
  import { blockName } from '$SCRIPT'
  console.log(blockName({ command: 'command hook 2', hookName: 'PostToolUse:Edit', message: 'x' }))
")
[ "$OUTPUT" = PostToolUse ] && ok || fail "blockName of a label is the hook event (got: $OUTPUT)"
OUTPUT=$(node --input-type=module -e "
  import { blockName } from '$SCRIPT'
  console.log(blockName({ command: 'npm run hook', hookName: 'PostToolUse:Edit', message: 'x' }))
")
[ "$OUTPUT" = "npm run hook" ] && ok || fail "a real command ending in hook is not a label (got: $OUTPUT)"

# ── 4. quoting is not happening: text that mentions hooks is not counted ──
S=s4-quoted
{
  prompt 'summarize'
  say "The report says hook_blocking_error fired and: $ISO"
  say "$ISO"
  say "PreToolUse:Bash hook error: $ISO"
  tool_use t1 Bash
  printf '{"type":"user","timestamp":"%s","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"t1","content":"PreToolUse:Bash hook error: %s"}]}}\n' "$(stamp)" "$ISO"
} > "$(session $S)"
run --session=$S
expect_empty "quoted hook text and a non-error result are not events"

# ── 5. hooks that could not run ──
S=s5-hook-errors
{
  prompt 'go'
  hook_err PreToolUse:Bash '.claude/hooks/guard-worktree-context.sh' 127 'Failed with non-blocking status code: /bin/sh: .claude/hooks/guard-worktree-context.sh: No such file or directory'
  # shellcheck disable=SC2016 # literal text, not an expansion
  hook_err Stop '"${CLAUDE_PLUGIN_ROOT}/hooks/verify-before-stop.sh"' 1 'jq: error'
  hook_err PreToolUse:Bash '.claude/hooks/guard-bulk-read.sh' 127 'Failed with non-blocking status code: /bin/sh: .claude/hooks/guard-bulk-read.sh: No such file or directory'
  hook_err PostToolUse:Write '.claude/hooks/no-absolute-paths.sh' 127 '.claude/hooks/no-absolute-paths.sh: line 12: jq: command not found'
} > "$(session $S)"
run --session=$S
expect_line '^\| [0-9]+ \| hook not found: guard-worktree-context.sh \| setup \| 1 \|' "myspec hook registered but missing: setup"
expect_line '^\| [0-9]+ \| hook failed \(exit 1\): verify-before-stop.sh \| myspec \|' "myspec hook crashing: myspec"
expect_line '^\| [0-9]+ \| hook not found: guard-bulk-read.sh \| project \|' "project's missing hook: project"
expect_line '^\| [0-9]+ \| hook failed \(exit 127\): no-absolute-paths.sh \| setup \| 1 \| hooks/no-absolute-paths.sh \| a command the hook calls is missing' "exit 127 from a command inside the hook: not 'script missing'"
expect_no_line 'hook not found: no-absolute-paths.sh' "a missing jq is not a missing script"
expect_line 'owner setup\): run /myspec:doctor' "setup footer"

# ── 6. subagent verdicts, continuations, and harness refusals ──
S=s6-subagents
{
  prompt 'implement the plan'
  for i in 1 2 3; do tool_use "h$i" Bash; tool_err "h$i" "This agent is isolated in the worktree /tmp/wt-$i, but this command runs elsewhere"; done
  tool_use x1 Bash; tool_err x1 'Exit code 1'
} > "$(session $S)"
F=$(subagent $S a1); meta $S a1 'Implement Task 2'
{ prompt 'Task 2'; say $'Work log\n\n**Status:** BLOCKED\nCannot reach the database.'; } > "$F"
F=$(subagent $S a2); meta $S a2 'Implement Task 3'
{ prompt 'Task 3'; say $'**Status:** NEEDS_CONTEXT\nThe spec does not say which role.'; } > "$F"
F=$(subagent $S a3); meta $S a3 'Probe executor'
{ prompt 'probes'; say $'P1 FAIL\nPROBES_FAILED'; } > "$F"
F=$(subagent $S a4); meta $S a4 'Implement Task 4'
{
  prompt 'Task 4'
  prompt '<system-reminder>harness note</system-reminder>'
  prompt '[handback-send-enforce] deliver your report'
  prompt 'The coordinator sent a message: fix finding 1'
  prompt 'The coordinator sent a message: fix finding 2'
  prompt 'The coordinator sent a message: fix finding 3'
  say '**Status:** DONE'
} > "$F"
F=$(subagent $S a5); meta $S a5 'Implement Task 5'
{ prompt 'Task 5'; prompt '<system-reminder>x</system-reminder>'; prompt '[tag] y'; prompt '[tag] z'; say '**Status:** DONE'; } > "$F"
run --session=$S
expect_line '^\| [0-9]+ \| harness refusal: harness-worktree-guard \| harness \| 3 \|' "harness refusals grouped, owner harness"
expect_line '^\| [0-9]+ \| subagent-blocked \| unknown \| 1 \| - \| Implement Task 2' "BLOCKED: unknown"
expect_line '^\| [0-9]+ \| subagent-needs-context \| project \| 1 \|' "NEEDS_CONTEXT: project"
expect_line '^\| [0-9]+ \| probes-failed \| project \| 1 \|' "PROBES_FAILED: project"
expect_line '^\| [0-9]+ \| subagent continued 3 times \| unknown \| 1 \| - \| Implement Task 4' "fix rounds counted"
expect_no_line 'Implement Task 5 \|' "harness injections are not fix rounds"
expect_no_line 'repeated Bash error' "a one-off tool error is not reported"
expect_line '^Slowest subagents: ' "slowest subagents listed"

# ── 6a. the worktree guard on a myspec state file is myspec's (#908) ──
S=s6a-state-file
GUARD='<tool_use_error>This session is isolated in the worktree /r/.claude/worktrees/wt. Edit the worktree copy of this file instead of the shared-checkout path.</tool_use_error>'
{
  prompt 'go'
  tool_use_on w1 Write /r/.claude/state/implement/f/rules.md; tool_err w1 "$GUARD"
  tool_use_on w2 Edit /r/.claude/state/sessions/abc.md; tool_err w2 "$GUARD"
  for i in 1 2 3; do tool_use_on "e$i" Edit "/r/src/a$i.js"; tool_err "e$i" "$GUARD"; done
} > "$(session $S)"
run --session=$S
expect_line '^\| [0-9]+ \| harness refusal: state-file-write \| myspec \| 2 \|' "a refused state file write: myspec"
expect_line '^\| [0-9]+ \| harness refusal: harness-worktree-guard \| harness \| 3 \|' "a refused source edit stays harness, counted apart"
S=s6a-one
{ prompt 'go'; tool_use_on w1 Edit /r/.claude/state/sessions/abc.md; tool_err w1 "$GUARD"; } > "$(session $S)"
run --session=$S
expect_line 'harness refusal: state-file-write \| myspec \| 1 \|' "one refused state file write is reported"

# ── 6aa. a Write or Edit of a file Claude Code does not count as read (#935) ──
S=s6aa-unread
UNREAD='File has not been read yet. Read it first before writing to it.'
{
  prompt 'go'
  for i in 1 2 3 4; do tool_use_on "u$i" "$([ $i = 4 ] && echo Edit || echo Write)" "/r/src/u$i.js"; tool_err "u$i" "<tool_use_error>$UNREAD</tool_use_error>"; done
  # A tool whose error quotes the same words, on the first line or below it.
  for i in 1 2 3; do tool_use "g$i" Bash; tool_err "g$i" $'Exit code 1\n'"FAIL expected: $UNREAD"; done
  for i in 1 2 3; do tool_use "m$i" mcp__fs__write; tool_err "m$i" "Error: upstream said: $UNREAD"; done
} > "$(session $S)"
run --session=$S
expect_line '^\| [0-9]+ \| harness refusal: write-before-read \| harness \| 4 \| - \| File has not been read yet' "a refused Write or Edit of an unread file: harness"
expect_no_line 'repeated Write error' "a refused Write of an unread file is not a tool error of unknown origin"
expect_line 'repeated Bash error \| unknown \| 3 \|' "a command that prints the refusal stays a tool error"
expect_line 'repeated mcp__fs__write error \| unknown \| 3 \|' "a tool error that quotes the refusal on its first line stays a tool error"

# ── 6b. review regressions ──
S=s6b-regressions
{
  prompt 'go'
  # A failing test run that prints a hook message is the tool's output.
  for i in 1 2 3; do tool_use "r$i" Bash; tool_err "r$i" $'Exit code 1\nhooks/tests/x.sh: FAIL expected: no work-isolation decision recorded'; done
  # Three parallel edits denied in one turn are one prompt, not three.
  printf '{"type":"assistant","timestamp":"%s","message":{"id":"msg_par","role":"assistant","content":[{"type":"tool_use","id":"p1","name":"Edit","input":{}}]}}\n' "$(stamp)"
  printf '{"type":"assistant","timestamp":"%s","message":{"id":"msg_par","role":"assistant","content":[{"type":"tool_use","id":"p2","name":"Edit","input":{}}]}}\n' "$(stamp)"
  printf '{"type":"assistant","timestamp":"%s","message":{"id":"msg_par","role":"assistant","content":[{"type":"tool_use","id":"p3","name":"Edit","input":{}}]}}\n' "$(stamp)"
  for i in 1 2 3; do tool_err "p$i" "PreToolUse:Edit hook error: $ISO"; done
  # Paths under a sibling of HOME keep their full name.
  for i in 1 2 3; do tool_use "h$i" Bash; tool_err "h$i" "cat: ${HOME}et/x: No such file"; done
} > "$(session $S)"
F=$(subagent $S b1); meta $S b1 'Conformance review'
{ prompt 'review'; say $'Earlier the executor returned PROBES_FAILED; that is now fixed.\n\n**Status:** DONE, not BLOCKED'; } > "$F"
run --session=$S
expect_no_line 'isolation-undecided' "hook text inside a tool's output is not a hook block; parallel denials are one turn"
expect_line "^\\| [0-9]+ \\| repeated Bash error \\| unknown \\| 3 \\| - \\| Exit code 1: hooks/tests/x.sh" "the failing test run stays a tool error"
expect_line "${HOME}et/x" "HOME is only shortened at a path boundary"
expect_no_line 'probes-failed|subagent-blocked' "verdict words mentioned in prose are not verdicts"

# ── 6c. harness entries are not fix rounds ──
# Auto-compaction's summary and isMeta injections (a forked skill's body) are
# not the controller sending the subagent back; a SendMessage continuation
# is, and arrives as isMeta with origin.kind "coordinator".
S=s6c-not-rounds
{ prompt 'go'; } > "$(session $S)"
compact() { printf '{"type":"user","isCompactSummary":true,"isVisibleInTranscriptOnly":true,"timestamp":"%s","message":{"role":"user","content":"This session is being continued from a previous conversation."}}\n' "$(stamp)"; }
injected() { printf '{"type":"user","isMeta":true,"timestamp":"%s","message":{"role":"user","content":"(No effort level given, reusing high)"}}\n' "$(stamp)"; }
coordinator() { printf '{"type":"user","isMeta":true,"origin":{"kind":"coordinator"},"timestamp":"%s","message":{"role":"user","content":"The coordinator sent a message: %s"}}\n' "$(stamp)" "$1"; }
F=$(subagent $S c1); meta $S c1 'Long task'
{ prompt 'Task 1'; compact; injected; compact; injected; compact; say '**Status:** DONE'; } > "$F"
F=$(subagent $S c2); meta $S c2 'Reworked task'
{ prompt 'Task 2'; coordinator 'fix 1'; coordinator 'fix 2'; coordinator 'fix 3'; say '**Status:** DONE'; } > "$F"
run --session=$S
expect_no_line '^\| [0-9]+ \| subagent continued .* Long task' "compaction summaries and injected bodies are not fix rounds"
expect_line '^\| [0-9]+ \| subagent continued 3 times \| unknown \| 1 \| - \| Reworked task' "coordinator continuations are fix rounds"

# ── 7. JSON mode ──
run --session=s6-subagents --json
if jq -e '.findings | length == 5' >/dev/null <<<"$OUTPUT"; then ok; else fail "json: five findings"; fi
if jq -e '.summary.subagents == 5' >/dev/null <<<"$OUTPUT"; then ok; else fail "json: subagent count"; fi
# --emit reads the subagents on its own (readSubagentsSlim in metrics.mjs).
run --session=s6-subagents --emit="$ROOT/runs.jsonl"
if jq -se 'map(select(.kind == "session")) | length == 1 and .[0].subagents == 5' "$ROOT/runs.jsonl" >/dev/null 2>&1; then ok
else fail "emit: the session record counts its 5 subagents (got: $(head -c 300 "$ROOT/runs.jsonl" 2>&1))"; fi

# ── 8. opt-out ──
echo '{ "aiDir": ".ai", "feedback": { "frictionReport": false } }' > "$WORK/.myspec.json"
run --session=s2-repeated-block
expect_exit 0 "config opt-out: exit 0"
expect_empty "config opt-out: silent"
echo '{ "aiDir": ".ai" }' > "$WORK/.myspec.json"
OUTPUT=$(cd "$WORK" && MYSPEC_DISABLE_FRICTION_REPORT=1 node "$SCRIPT" --projects-dir="$PROJECTS" --session=s2-repeated-block 2>&1); STATUS=$?
expect_exit 0 "env opt-out: exit 0"
expect_empty "env opt-out: silent"
OUTPUT=$(cd "$WORK" && MYSPEC_DISABLE_FRICTION_REPORT=1 node "$SCRIPT" --projects-dir="$PROJECTS" --session=s2-repeated-block --json 2>&1)
if jq -e '.disabled == true and (.findings | length == 0)' >/dev/null <<<"$OUTPUT"; then ok; else fail "opt-out in JSON mode prints parseable JSON"; fi
# The opt-out is read from the checkout root, not the working directory.
git -C "$WORK" init -q
mkdir -p "$WORK/sub"
echo '{ "aiDir": ".ai", "feedback": { "frictionReport": false } }' > "$WORK/.myspec.json"
OUTPUT=$(cd "$WORK/sub" && node "$SCRIPT" --projects-dir="$PROJECTS" --session=s2-repeated-block 2>&1)
expect_empty "config opt-out applies from a subdirectory"
rm -rf "$WORK/.git" "$WORK/sub"
echo '{ "aiDir": ".ai" }' > "$WORK/.myspec.json"

# ── 9. lookup and failure modes ──
run --transcript="$(session s2-repeated-block)"
expect_line 'isolation-undecided' "--transcript path works"
run --session=does-not-exist
expect_exit 2 "missing transcript: exit 2"
echo '{"type":"summary","summary":"x"}' > "$(session s9-unknown)"
run --session=s9-unknown
expect_exit 3 "unrecognized format: exit 3"
run
expect_exit 1 "no arguments: usage error"

# ── 9b. a resumed session: several ids scanned as one run (#170) ──
# Two blocks in the first id and one in the resumed id cross the threshold
# only together; each id's subagents are read from its own directory.
{ prompt 'fix the bug'; for i in 1 2; do tool_use "r$i" Edit; tool_err "r$i" "PreToolUse:Edit hook error: $ISO"; done; } > "$(session s10-first)"
{ prompt 'continue'; tool_use r3 Edit; tool_err r3 "PreToolUse:Edit hook error: $ISO"; } > "$(session s10-resumed)"
F=$(subagent s10-resumed b1); meta s10-resumed b1 'Implement Task 7'
{ prompt 'Task 7'; say $'**Status:** BLOCKED\nNo credentials.'; } > "$F"
run --session=s10-first
expect_empty "first id alone: below threshold"
run --session=s10-first,s10-resumed
expect_exit 0 "two ids: exit 0"
expect_line '^\| [0-9]+ \| hook block: isolation-undecided \| myspec \| 3 \|' "two ids: events counted across the chain"
expect_line '^\| [0-9]+ \| subagent-blocked \| unknown \| 1 \| - \| Implement Task 7' "two ids: the resumed id's subagents are read"
expect_line '^friction-scan: session s10-firs' "two ids: header names the first id"
run --session=s10-first,does-not-exist
expect_exit 0 "one id of several missing: still scans the rest"
expect_line 'no transcript found for session does-not-exist' "one id of several missing: named on stderr"
run --session=nope-1,nope-2
expect_exit 2 "every id missing: exit 2"

# ── 9c. evidence per row and --prompt=<n> (#674) ──
# A row carries the call that failed, the first lines of its error and the
# turns it came from, so it can turn into a prompt for a fresh session
# without opening the transcript.
bash_use() { printf '{"type":"assistant","timestamp":"%s","message":{"role":"assistant","content":[{"type":"tool_use","id":"%s","name":"Bash","input":{"command":%s}}]}}\n' "$(stamp)" "$1" "$(js "$2")"; }
S=s11-evidence
{
  prompt 'ship it'
  for i in 1 2 3; do bash_use "e$i" "git checkout feat/some-branch && ls $HOME/proj"; tool_err "e$i" $'Exit code 1\nfeat/some-branch\nerror: pathspec did not match'; done
  # shellcheck disable=SC2016 # literal text, not an expansion
  hook_err PreToolUse:Write '"${CLAUDE_PLUGIN_ROOT}/hooks/no-absolute-paths.sh"' 127 '/bin/sh: .claude/hooks/no-absolute-paths.sh: No such file or directory'
} > "$(session $S)"
F=$(subagent $S n1); meta $S n1 'Implement Task 9'
{ prompt 'Task 9'; say '**Status:** NEEDS_CONTEXT'; } > "$F"
run --session=$S
expect_line '^\| 1 \| hook not found: no-absolute-paths.sh \| setup \| 1 \|' "rows are numbered"
expect_line '^\| 2 \| repeated Bash error \| unknown \| 3 \|' "rows are numbered in table order"
expect_line '^\| 3 \| subagent-needs-context \| project \| 1 \|' "a row with no evidence is still printed"
expect_line '^- [0-9a-f]{8} recommended: the myspec install of this project, owner setup \(row 1\)$' "the footer lists the setup prompt"
expect_line '^- [0-9a-f]{8} optional: failed commands and tool calls, owner unknown \(row 2\)$' "the footer lists the tool error prompt"
expect_no_line '^- .*(row|rows) .*3' "a row with no evidence is in no prompt"
run --session=$S --json
if jq -e '.findings[1].sample.call == "git checkout feat/some-branch && ls ~/proj"' >/dev/null <<<"$OUTPUT"; then ok; else fail "json: sample call, home shortened"; fi
if jq -e '.findings[1].sample.error | test("^Exit code 1\nfeat/some-branch\nerror: pathspec")' >/dev/null <<<"$OUTPUT"; then ok; else fail "json: sample error keeps its first lines"; fi
if jq -e '.findings[1].refs == ["main:e1","main:e2","main:e3"]' >/dev/null <<<"$OUTPUT"; then ok; else fail "json: turn refs"; fi
if jq -e '.findings[2].sample == null and .findings[2].prompt == false and .findings[1].prompt == true' >/dev/null <<<"$OUTPUT"; then ok; else fail "json: prompt flag follows evidence"; fi
run --session=$S --prompt=2
expect_exit 0 "--prompt: exit 0"
expect_line 'Session ids: s11-evidence$' "prompt: session id"
expect_line 'Turns: main:e1, main:e2, main:e3' "prompt: turn refs"
expect_line 'git checkout feat/some-branch && ls ~/proj' "prompt: the failing call, home shortened"
expect_line 'error: pathspec did not match' "prompt: the error lines"
expect_line 'Count: 3' "prompt: the count"
expect_line 'Owner the scan assigned: unknown' "prompt: the owner"
expect_line '/myspec:root-cause-debugging' "prompt: non-myspec rows get a root-cause task"
expect_line 'wherever this project tracks' "prompt: no issue directory is assumed"
expect_no_line 'ai/issues|^\|' "prompt: no fixed directory, no table"
expect_no_line '/myspec:update' "prompt: only setup rows point at update"
run --session=$S --prompt=1
expect_line '/myspec:root-cause-debugging' "setup prompt: root-cause task"
expect_line '/myspec:update' "setup prompt: points at /myspec:update"
run --session=$S --prompt=3
expect_exit 1 "--prompt on a row with no evidence: exit 1"
expect_line 'row 3 has no evidence' "--prompt on a row with no evidence: says why"
run --session=$S --prompt=9
expect_exit 1 "--prompt past the last row: exit 1"
run --session=$S --prompt=x
expect_exit 1 "--prompt with no number: exit 1"
run --session=s2-repeated-block --prompt=1
expect_line 'myspec repository' "myspec prompt: an issue in the myspec repo"
expect_line 'details of this project' "myspec prompt: strip project details"
expect_no_line 'root-cause-debugging' "myspec prompt: not the project root-cause path"
run --session=s10-first,s10-resumed --prompt=1
expect_line 'Session ids: s10-first, s10-resumed$' "prompt: every id of a resumed chain"
expect_line "Transcripts: .*/s10-first.jsonl, .*/s10-resumed.jsonl" "prompt: the transcripts actually read"
run --session=$S --prompt
expect_exit 1 "bare --prompt: exit 1, not row 1"
run --session=$S --prompt=0x1
expect_exit 1 "--prompt=0x1: exit 1"

# Evidence from each event shape: a PreToolUse block (tags stripped, first
# event kept), a PostToolUse attachment tied to its call, a Stop hook with no
# call and no findable turn, and a home path cut by the line limit.
use_with() { printf '{"type":"assistant","timestamp":"%s","message":{"id":"msg_%s","role":"assistant","content":[{"type":"tool_use","id":"%s","name":"%s","input":%s}]}}\n' "$(stamp)" "$1" "$1" "$2" "$3"; }
LONG="$(printf 'z%.0s' $(seq 190))$HOME/secret/file"
S=s12-shapes
{
  prompt 'go'
  for i in 1 2 3; do
    use_with "w$i" Write "$(jq -cn --arg p "$HOME/proj/a$i.ts" '{file_path:$p}')"
    if [ $i = 1 ]; then why='first'; else why='later'; fi
    tool_err "w$i" "<tool_use_error>PreToolUse:Write hook error: $ISO $why</tool_use_error>"
  done
  for i in 1 2 3; do
    use_with "p$i" Edit '{"file_path":"src/x.ts"}'
    printf '{"type":"attachment","timestamp":"%s","attachment":{"type":"hook_blocking_error","hookName":"PostToolUse:Edit","toolUseID":"p%s","blockingError":{"blockingError":"lint found 2 problems","command":".claude/hooks/lint-on-save.sh"}}}\n' "$(stamp)" "$i"
  done
  for i in 1 2 3; do hook_block Stop '.claude/hooks/verify-before-stop.sh' 'Verification did not pass (test). Fix failures'; done
  for i in 1 2 3; do use_with "l$i" Read '{"file_path":"x"}'; tool_err "l$i" "$LONG"; done
} > "$(session $S)"
run --session=$S --json
if jq -e '[.findings[] | select(.pattern == "hook block: isolation-undecided")][0].sample | .call == "Write ~/proj/a1.ts" and (.error | startswith("BLOCKED: no work-isolation") and endswith("first") and (contains("tool_use_error") | not))' >/dev/null <<<"$OUTPUT"; then ok; else fail "json: PreToolUse block keeps the first call and error, tags stripped"; fi
if jq -e '[.findings[] | select(.pattern == "hook block: isolation-undecided")][0].refs == ["main:msg_w1","main:msg_w2","main:msg_w3"]' >/dev/null <<<"$OUTPUT"; then ok; else fail "json: PreToolUse refs are message ids"; fi
if jq -e '[.findings[] | select(.pattern == "hook block: lint-on-save.sh")][0] | .sample.call == "Edit src/x.ts" and .refs == ["main:msg_p1","main:msg_p2","main:msg_p3"]' >/dev/null <<<"$OUTPUT"; then ok; else fail "json: PostToolUse attachment tied to its call"; fi
if jq -e '[.findings[] | select(.pattern == "hook block: project-verification")][0] | .sample.call == "" and .refs == [] and .prompt == true' >/dev/null <<<"$OUTPUT"; then ok; else fail "json: a Stop hook has no call and no made-up refs"; fi
N_STOP=$(jq '[.findings[].pattern] | index("hook block: project-verification") + 1' <<<"$OUTPUT")
N_LONG=$(jq '[.findings[].pattern] | index("repeated Read error") + 1' <<<"$OUTPUT")
run --session=$S --prompt="$N_STOP"
expect_no_line '^- Turns:' "prompt: no Turns line when no turn can be found"
run --session=$S --prompt="$N_LONG"
expect_line 'z~/secret' "prompt: a home path is shortened before the line limit"
expect_no_line "$(dirname "$HOME")/" "prompt: no part of the home path survives the cut"
# A hook row's message is in an attachment record keyed by the tool use id,
# not in the message or its tool_result (#777): the prompt names both.
run --session=$S --json
if jq -e '[.findings[] | select(.pattern == "hook block: lint-on-save.sh")][0].toolUses == {"main:msg_p1":["p1"],"main:msg_p2":["p2"],"main:msg_p3":["p3"]}' >/dev/null <<<"$OUTPUT"; then ok; else fail "json: a hook row maps each turn to its tool use ids"; fi
N_POST=$(jq '[.findings[].pattern] | index("hook block: lint-on-save.sh") + 1' <<<"$OUTPUT")
N_PRE=$(jq '[.findings[].pattern] | index("hook block: isolation-undecided") + 1' <<<"$OUTPUT")
run --session=$S --prompt="$N_POST"
expect_line '^- Turns: main:msg_p1 \(tool use p1\), main:msg_p2 \(tool use p2\), main:msg_p3 \(tool use p3\)' "hook prompt: each turn names its tool use id"
expect_line '"type":"attachment".*"type":"hook_blocking_error".*"toolUseID"' "hook prompt: names the record that holds the message"
expect_line 'not the tool_result' "hook prompt: says the tool_result does not hold it"
run --session=$S --prompt="$N_PRE"
expect_no_line 'hook_blocking_error|tool use w1' "PreToolUse prompt: the message is in the tool_result, no record line"
S=s12b-hook-error-record
{
  prompt 'go'
  use_with q1 Bash '{"command":"ls"}'
  printf '{"type":"attachment","timestamp":"%s","attachment":{"type":"hook_non_blocking_error","hookName":"PreToolUse:Bash","toolUseID":"q1","command":".claude/hooks/gone.sh","exitCode":127,"stderr":"/bin/sh: .claude/hooks/gone.sh: No such file or directory"}}\n' "$(stamp)"
} > "$(session $S)"
run --session=$S --prompt=1
expect_line '^- Turns: main:msg_q1 \(tool use q1\)' "hook-error prompt: the turn names its tool use id"
expect_line '"type":"hook_non_blocking_error"' "hook-error prompt: names the non-blocking record"

# Two rows can share a Pattern ("repeated Bash error"), and rows reorder as
# counts change while the session runs. A key per row, stable across runs,
# picks the row the user saw.
S=s13-keys
{
  prompt 'go'
  for i in 1 2 3; do bash_use "g$i" "git checkout x"; tool_err "g$i" $'Exit code 1\npathspec x did not match'; done
  for i in 1 2 3; do bash_use "n$i" "npm test"; tool_err "n$i" $'Exit code 1\n2 tests failed'; done
} > "$(session $S)"
run --session=$S
# prompt_key <text of the prompt's footer line>
prompt_key() { grep -E "^- [0-9a-f]{8} .*$1" <<<"$OUTPUT" | cut -d' ' -f2; }
KEY_TOOLS=$(prompt_key 'failed commands')
UNTIL=$(grep -oE -- '--until=[^:]+:[0-9]+:[0-9.]+Z' <<<"$OUTPUT")
if [ -n "$KEY_TOOLS" ] && [ -n "$UNTIL" ]; then ok; else fail "footer lists the prompt's key and the scan's last time"; fi
run --session=$S --json
KEY_GIT=$(jq -r '.findings[] | select(.detail | test("pathspec")).key' <<<"$OUTPUT")
run --session=$S --prompt-key="$KEY_TOOLS" "$UNTIL"
BEFORE=$OUTPUT
F=$(subagent $S late); meta $S late 'Task 1'
{ prompt 'Task 1'; for i in 1 2 3; do bash_use "s$i" "make"; tool_err "s$i" $'Exit code 2\nlate failure'; done; } | sed 's/T10:/T11:/' > "$F"
# One more npm failure: the npm row now sorts first, and the git row moves.
# Written an hour later: stamp() runs in a subshell, so its clock stands still.
{ bash_use n4 "npm test"; tool_err n4 $'Exit code 1\n2 tests failed'; } | sed 's/T10:/T11:/' >> "$(session $S)"
run --session=$S --prompt-key="$KEY_TOOLS" "$UNTIL"
expect_exit 0 "--until: exit 0"
expect_no_line 'late failure' "--until: a subagent's later entries are left out"
if [ "$OUTPUT" = "$BEFORE" ]; then ok; else fail "--until: a rerun after the transcript grew prints the same prompt"; fi
run --session=$S --prompt-key="$KEY_TOOLS"
expect_line '^- Count: 4$' "without --until the rerun counts the new failure"
run --session=$S --prompt-key="$KEY_GIT"
expect_line 'pathspec x did not match' "--prompt-key takes a row's key: prints the prompt that holds it"
run --session=$S --prompt-key=deadbeef
expect_exit 1 "--prompt-key with no such prompt: exit 1"
expect_line 'no prompt with key deadbeef' "--prompt-key with no such prompt: says so"
run --session=$S --prompt-key="$KEY_TOOLS,deadbeef"
expect_exit 1 "one key of several unknown: exit 1"
expect_no_line '^Task:' "one key of several unknown: prints no prompt"
run --session=$S --until=2020-01-01
expect_exit 0 "--until before the first entry: nothing to report, not an unknown format"
expect_empty "--until before the first entry: prints nothing"
for bad in --until=yesterday --until= --until; do
  run --session=$S "$bad"
  expect_exit 1 "$bad: exit 1"
done

# An uncaught Node error opens with where it was thrown and ends with the
# Node version, the same lines for unrelated crashes: the message between
# them tells them apart, and is the row's detail (#948).
# node_crash <message> [<location>] [<source line>]
node_crash() { printf 'Exit code 1\n%s\n%s\n    ^\n\n%s\n    at async run (file:///w/run.mjs:3:1)\n\nNode.js v24.1.0' "${2:-node:internal/modules/run_main:107}" "${3:-    triggerUncaughtException(}" "$1"; }
CJS='ERROR: Top-level await is currently not supported with the "cjs" output format'
STRICT="locator.fill: Error: strict mode violation: getByLabel('Email') resolved to 2 elements"
S=s15-node-unrelated
{
  prompt 'go'
  bash_use u1 "npx tsx check.ts"; tool_err u1 "$(node_crash "Error: Transform failed with 1 error:"$'\n'"/w/check.ts:3:10: $CJS")"
  bash_use u2 "node a.mjs"; tool_err u2 "$(node_crash "$STRICT")"
  bash_use u3 "node b.mjs"; tool_err u3 "$(node_crash 'page.goto: net::ERR_INVALID_URL at file://ring.html/')"
  # The same, thrown in the script's own file.
  bash_use u4 "node c.mjs"; tool_err u4 "$(node_crash 'Error: no config' file:///w/c.mjs:1 'throw new Error(')"
  bash_use u5 "node d.mjs"; tool_err u5 "$(node_crash 'TypeError: x is not a function' file:///w/d.mjs:9 'x()')"
  bash_use u6 "node e.mjs"; tool_err u6 "$(node_crash "SyntaxError: Unexpected token ';'" file:///w/e.mjs:4 'let x = ;')"
  # The same message line, a different one under it.
  i=0; for why in "'a' !== 'b'" "'tax' !== 'net'" "true !== false"; do i=$((i + 1))
    bash_use "v$i" "node v.mjs"; tool_err "v$i" "$(node_crash "AssertionError [ERR_ASSERTION]: Expected values to be strictly equal:"$'\n\n'"$why")"; done
  # Longer values: node:assert prints a diff under a fixed line.
  i=0; for why in $'+ {\n+   total: 1\n+ }\n- {}' $'+ [\n+   \'x\'\n+ ]\n- []' $'+ \'net\'\n- \'gross\''; do i=$((i + 1))
    bash_use "x$i" "node x.mjs"; tool_err "x$i" "$(node_crash "AssertionError [ERR_ASSERTION]: Expected values to be strictly deep-equal:"$'\n+ actual - expected\n\n'"$why")"; done
  # A rejection with no Error: its reason comes past the cut.
  i=0; for why in timeout "no login" "bad token"; do i=$((i + 1))
    bash_use "w$i" "node w.mjs"; tool_err "w$i" "$(node_crash "UnhandledPromiseRejection: This error originated either by throwing inside of an async function without a catch block, or by rejecting a promise which was not handled with .catch(). The promise rejected with the reason \"$why\"." node:internal/process/promises:392 '      new UnhandledPromiseRejection(reason);')"; done
} > "$(session $S)"
run --session=$S
expect_empty "unrelated Node crashes, once each: no repeated error"

S=s16-node-same
{
  prompt 'go'
  for i in 1 2 3; do bash_use "a$i" "node a.mjs"; tool_err "a$i" "$(node_crash "$STRICT")"; done
  for i in 1 2 3; do bash_use "b$i" "npx tsx c.ts"; tool_err "b$i" "$(node_crash "Error: Transform failed with 1 error:"$'\n'"$(printf '/work%.0s' $(seq $((i * 9))))/c$i.ts:$i:10: $CJS")"; done
  # The script printed something before it crashed.
  for i in 1 2 3; do bash_use "c$i" "node p.mjs"; tool_err "c$i" "$(node_crash 'Error: no config' file:///w/p.mjs:$i 'throw e' | sed $'s/^Exit code 1$/&\\\nloading/')"; done
} > "$(session $S)"
run --session=$S
expect_line "\\| repeated Bash error \\| unknown \\| 3 \\| - \\| Exit code 1: locator.fill: Error: strict mode violation: getByLabel\\('Email'\\) resolved to 2 elements \\|" "the same Node crash three times: one row, its detail the message"
expect_line '\| repeated Bash error \| unknown \| 3 \| - \| Exit code 1: ERROR: Top-level await is currently not supported' "a failed transform in files with long paths: one row, its ERROR text"
expect_line '\| repeated Bash error \| unknown \| 3 \| - \| Exit code 1: Error: no config \|' "a crash after the script's own output: the detail is the message"
expect_no_line 'node:internal|Node\.js v' "no row shows Node's own frame"
run --session=$S --prompt=1
expect_line '^    /work.*/c1.ts:1:10: ERROR: Top-level await' "prompt: the message and its file are within the lines it shows"
expect_line '^    node:internal/modules/run_main:107$' "prompt: still says where the error was thrown"
expect_no_line 'triggerUncaughtException' "prompt: leaves out the source line Node prints"
expect_line '^    Error: no config$' "prompt: a crash after the script's own output shows its message"

# A long path in the message does not split one crash, and a failed
# JSON.parse has no caret.
S=s18-node-shapes
{
  prompt 'go'
  for i in 1 2 3; do bash_use "m$i" "node m.mjs"; tool_err "m$i" "$(node_crash "Error [ERR_MODULE_NOT_FOUND]: Cannot find module '$(printf '/work%.0s' $(seq $((i * 9))))/nope.mjs' imported from /w/m.mjs")"; done
  for i in 1 2 3; do bash_use "j$i" "node j.mjs"; tool_err "j$i" $'Exit code 1\n<anonymous_script>:1\n\n\nSyntaxError: Unexpected end of JSON input\n    at JSON.parse (<anonymous>)\n\nNode.js v24.1.0'; done
} > "$(session $S)"
run --session=$S
expect_line "unknown \\| 3 \\| - \\| Exit code 1: Error \\[ERR_MODULE_NOT_FOUND\\]" "paths of different lengths: one row"
expect_line 'unknown \| 3 \| - \| Exit code 1: SyntaxError: Unexpected end of JSON input \|' "a failed JSON.parse: the detail is the message"

# A test run that prints a crash and goes on is its own output, not a crash.
S=s17-node-in-output
{
  prompt 'go'
  i=0; for m in one two three; do i=$((i + 1)); bash_use "t$i" "npm test"; tool_err "t$i" "$(node_crash "Error: $m" | sed $'s/^Exit code 1$/&\\\nTAP version 13/; s/^Node.js v.*/# fail 1/')"; done
} > "$(session $S)"
run --session=$S
expect_line '\| repeated Bash error \| unknown \| 3 \| - \| Exit code 1: TAP version 13 \|' "a crash inside a test run's output does not name the row"

# Secrets in a failing call or its error are masked before they reach a
# prompt meant to be pasted, and maybe drafted into a public issue.
S=s14-secrets
{
  prompt 'go'
  for i in 1 2 3; do
    bash_use "c$i" "curl -H 'Authorization: Bearer abc123SECRET' https://bot:hunter2SECRET@example.com/x GITHUB_TOKEN=ghp_0123456789abcdefSECRET"
    tool_err "c$i" $'Exit code 22\napi_key=sk-live-SECRETVALUE rejected'
  done
} > "$(session $S)"
run --session=$S --prompt=1
expect_no_line 'SECRET' "prompt: secrets in the call and error are masked"
expect_line 'curl -H' "prompt: the rest of the call stays"
expect_line '<redacted>' "prompt: a masked value is marked"
run --session=$S
expect_line 'repeated Bash error' "table: the row is there"
expect_no_line 'SECRET' "table: secrets in a tool error are masked"

# ── 9d. one hook on one file is one finding; a block the next edit clears is the hook working (#783) ──
# A PostToolUse hook that blocks one file with different messages used to
# split into one row per message, and different messages once each were never
# reported. Blocks the next edit cleared summed into a false repeat.
edit_use() { use_with "$1" Edit "{\"file_path\":$(js "$2")}"; }
post_block() { printf '{"type":"attachment","timestamp":"%s","attachment":{"type":"hook_blocking_error","hookName":"PostToolUse:Edit","toolUseID":"%s","blockingError":{"blockingError":%s,"command":".claude/hooks/check-on-edit.sh"}}}\n' "$(stamp)" "$1" "$(jsl "$2")"; }
lint() { printf 'src/a.js: line %s, col 5, Error - %s (%s)' "$1" "$2" "$3"; }
S=s15-one-hook-one-file
{
  prompt 'go'
  i=0
  for rule in rule-a rule-b rule-c; do
    for n in 1 2 3; do i=$((i + 1)); edit_use "f$i" src/a.js; post_block "f$i" "$(lint "$n" "'v' is wrong" "$rule")"; done
  done
  edit_use f10 src/a.js
} > "$(session $S)"
run --session=$S
expect_line '^\| 1 \| hook block: check-on-edit.sh \| project \| 9 \|' "one hook, one file, three messages: one row of 9"
expect_no_line '^\| 2 \|' "one hook, one file, three messages: no second row"
run --session=$S --prompt=1
expect_line 'rule-a' "prompt: lists the first message"
expect_line 'rule-b' "prompt: lists the second message"
expect_line 'rule-c' "prompt: lists the third message"
S=s16-three-rules-in-a-row
{
  prompt 'go'
  i=0
  for rule in rule-a rule-b rule-c; do i=$((i + 1)); edit_use "g$i" src/a.js; post_block "g$i" "$(lint 1 "'v' is wrong" "$rule")"; done
  edit_use g4 src/a.js
} > "$(session $S)"
run --session=$S
expect_line '^\| 1 \| hook block: check-on-edit.sh \| project \| 3 \|' "three messages in a row on one file are reported"
S=s17-cleared-each-time
{
  prompt 'go'
  for i in 1 2 3; do edit_use "h$i" src/a.js; post_block "h$i" "$(lint 1 "'v' is wrong" rule-a)"; edit_use "c$i" src/a.js; done
} > "$(session $S)"
run --session=$S
expect_empty "a block the next edit clears is not a repeat"
# The same entry twice is one edit, not a blocked neighbour of itself.
S=s17b-duplicate-entry
{
  prompt 'go'
  for i in 1 2 3; do e=$(edit_use "d$i" src/a.js); printf '%s\n%s\n' "$e" "$e"; post_block "d$i" "$(lint 1 "'v' is wrong" rule-a)"; edit_use "dc$i" src/a.js; done
} > "$(session $S)"
run --session=$S
expect_empty "a duplicated edit entry does not make a run"
# A failed edit ran no PostToolUse hook, so it does not break a run.
S=s17c-failed-edit-between
{
  prompt 'go'
  for i in 1 2 3; do edit_use "b$i" src/a.js; post_block "b$i" "$(lint 1 "'v' is wrong" rule-a)"; edit_use "x$i" src/a.js; tool_err "x$i" 'String to replace not found in file.'; done
} > "$(session $S)"
run --session=$S
expect_line '^\| [0-9]+ \| hook block: check-on-edit.sh \| project \| 3 \|' "failed edits between blocks do not break the run"
S=s18-two-subagents
{ prompt 'go'; } > "$(session $S)"
F=$(subagent $S x1); meta $S x1 'Task 1'
{ prompt 'Task 1'; edit_use k1 src/a.js; post_block k1 "$(lint 1 "'v' is wrong" rule-a)"; edit_use k2 src/a.js; post_block k2 "$(lint 2 "'w' is wrong" rule-b)"; edit_use k3 src/a.js; say '**Status:** DONE'; } > "$F"
F=$(subagent $S x2); meta $S x2 'Task 2'
{ prompt 'Task 2'; edit_use m1 src/a.js; post_block m1 "$(lint 3 "'u' is wrong" rule-c)"; edit_use m2 src/a.js; post_block m2 "$(lint 1 "'v' is wrong" rule-a)"; edit_use m3 src/a.js; say '**Status:** DONE'; } > "$F"
run --session=$S
expect_line '^\| 1 \| hook block: check-on-edit.sh \| project \| 4 \|' "two subagents, one hook, one file: one row"
expect_line '^- [0-9a-f]{8} recommended: hook check-on-edit.sh, owner project \(row 1\)$' "two subagents, one hook, one file: one prompt"
run --session=$S --prompt=1
expect_line 'rule-a' "two subagents prompt: first message"
expect_line 'rule-b' "two subagents prompt: second message"
expect_line 'rule-c' "two subagents prompt: third message"

# ── 9e. rows that one fix is likely to cover share a prompt (#784, #1007) ──
# A prompt per row sent several sessions after one cause. Rows are split by
# what a fix would change, and a split that hides a second cause is as wrong
# as a missing one, so each merge below sits next to a pair that stays apart.
S=s19-siblings
{
  prompt 'go'
  for f in a b; do for i in 1 2 3; do edit_use "$f$i" "src/$f.js"; post_block "$f$i" "$(lint "$i" "'v' is wrong" rule-a)"; done; done
  for i in 1 2 3; do bash_use "z$i" "make build"; tool_err "z$i" $'Exit code 2\nbuild failed'; done
  for i in 1 2 3; do hook_block Stop 'node .claude/hooks/format.mjs' 'format the files'; hook_block Stop 'node .claude/hooks/types.mjs' 'fix the types'; done
} > "$(session $S)"
run --session=$S
expect_line 'recommended: hook check-on-edit.sh, owner project \(rows [0-9], [0-9]\)$' "one hook on two files: one prompt"
expect_line 'recommended: hook format.mjs, owner project \(row [0-9]\)$' "two hooks run by one interpreter: a prompt each (format)"
expect_line 'recommended: hook types.mjs, owner project \(row [0-9]\)$' "two hooks run by one interpreter: a prompt each (types)"
run --session=$S --prompt="$(grep -E '^- .*check-on-edit' <<<"$OUTPUT" | grep -oE '[0-9], [0-9]' | cut -d, -f1)"
expect_line 'src/a\.js' "shared prompt: evidence of the first row"
expect_line 'src/b\.js' "shared prompt: evidence of the second row"
expect_line 'group them by cause first' "shared prompt: does not claim one cause"
expect_no_line 'build failed|format the files' "shared prompt: no row of another target"
expect_line 'open pull requests' "prompt: claim step searches open pull requests"
expect_line 'not only on the default branch' "prompt: claim step looks at issue files in open pull requests"
expect_line 'stop and tell me' "prompt: claim step stops when another session has it"
if [ "$(grep -c 'grep the id after main:' <<<"$OUTPUT")" -eq 1 ]; then ok; else fail "shared prompt: explains the turn ids once"; fi
run --session=s2-repeated-block --prompt=1
expect_line 'open pull requests' "myspec prompt: claim step too"

# Two hooks never get one name, whatever runs them: each command below stands
# for a pair, a and b, that must give two prompts.
S=s19b-hook-names
i=0
while IFS= read -r cmd; do
  i=$((i + 1))
  { prompt 'go'; for n in 1 2 3; do hook_block Stop "$cmd" 'no'; hook_block Stop "${cmd//HOOK_A/HOOK_B}" 'no'; done; } > "$(session "$S$i")"
  run --session="$S$i"
  if [ "$(grep -cE '^- [0-9a-f]{8} recommended: hook .*HOOK_[AB]' <<<"$OUTPUT")" -eq 2 ]; then ok; else fail "two hooks, two prompts: $cmd (got: $(grep '^- ' <<<"$OUTPUT"))"; fi
  expect_no_line 's3cr' "a secret in a hook's command is masked: $cmd"
done <<'CMDS'
CI=1 .claude/hooks/HOOK_A.sh
CI=1 node .claude/hooks/HOOK_A.mjs
node --import ./reg.mjs .claude/hooks/HOOK_A.mjs
"/w/My Project/.claude/hooks/HOOK_A.sh" --quiet
bash .claude/hooks/HOOK_A
uv run .claude/hooks/HOOK_A.py
env API_TOKEN=s3cr.etvalue .claude/hooks/HOOK_A.sh
npm run HOOK_A
CMDS
# A PreToolUse block can name its command in brackets.
S=s19c-pretool-command
{ prompt 'go'; for h in no-sleep guard-db; do for n in 1 2 3; do bash_use "$h$n" ls; tool_err "$h$n" "PreToolUse:Bash hook error: [node .claude/hooks/$h.mjs]: no $h"; done; done; } > "$(session $S)"
run --session=$S
expect_line 'recommended: hook no-sleep.mjs, owner project \(row [12]\)$' "PreToolUse block with a command: named (no-sleep)"
expect_line 'recommended: hook guard-db.mjs, owner project \(row [12]\)$' "PreToolUse block with a command: named (guard-db)"
# A credential that the detail's cut would split is masked first.
S=s19d-cut-secret
{ prompt 'go'; for n in 1 2 3; do bash_use "u$n" "git fetch"; tool_err "u$n" "$(printf 'x%.0s' $(seq 115)) https://bob:hunter2secretpass@example.com/x.git"; done; } > "$(session $S)"
run --session=$S
expect_line 'repeated Bash error' "a long error with a credential is reported"
expect_no_line 'hunter2' "a credential at the cut is masked in the table"

# The session this was reported from: a myspec hook, Claude Code's own
# refusals of two kinds, and a call Claude Code put off for a message.
CWD_REFUSAL="This session is isolated in the worktree /r/wt, but this command's working directory resolved to the shared checkout (/r). Refusing to run it there"
GIT_REFUSAL='This session is isolated in the worktree /r/wt, but this command runs git outside it, in the shared checkout or another worktree (/r). Refusing to run it'
PUT_OFF='<tool_use_error>This call has not run, because a message for you came first. Read it below, and make the call again if it still fits.</tool_use_error>'
S=s20-reported
{
  prompt 'go'
  for i in 1 2 3 4 5; do bash_use "i$i" "echo $i > f$i"; tool_err "i$i" "PreToolUse:Bash hook error: This relative path was judged as /r/f$i. $ISO"; done
  for i in 1 2 3; do bash_use "g$i" "git -C /r status"; tool_err "g$i" "$GIT_REFUSAL"; done
  for i in 1 2 3; do bash_use "c$i" "ls"; tool_err "c$i" "$CWD_REFUSAL"; done
  bash_use p1 ls; tool_err p1 "$PUT_OFF"
  tool_use_on p2 Read /r/a; tool_err p2 "$PUT_OFF"
  tool_use_on p3 Edit /r/a; tool_err p3 "$PUT_OFF"
} > "$(session $S)"
run --session=$S
expect_line 'harness refusal: interrupted-by-message \| harness \| 3 \|' "one message over three tools: one row, owner harness"
expect_line 'harness refusal: harness-worktree-cwd \| harness \| 3 \|' "a subagent that can run no command: its own row"
expect_line 'harness refusal: harness-worktree-guard \| harness \| 3 \|' "a refused git command: its own row"
expect_line 'recommended: hook require-isolation-decision.sh, owner myspec \(row 1\)$' "the myspec hook is the one recommended prompt"
expect_line 'optional: refusals by Claude Code itself, owner harness \(rows 2, 3, 4\)$' "refusals share one optional prompt"
if [ "$(grep -cE '^- [0-9a-f]{8} ' <<<"$OUTPUT")" -eq 2 ]; then ok; else fail "the reported session: two prompts"; fi
run --session=$S --prompt=2,1,3
if [ "$(grep -cE '^===== prompt [0-9a-f]{8} =====$' <<<"$OUTPUT")" -eq 2 ]; then ok; else fail "--prompt with several rows: each prompt once, with its opening line"; fi
run --session=$S --prompt=2
expect_no_line '^=====' "one prompt: no opening line"
expect_line 'Decide for each row .*whether this project or myspec can prevent it' "optional prompt: asks first whether a fix is possible"
expect_line 'needs nothing' "optional prompt: may end with no fix"

# One hook that blocks for several owners is several fixes, and one fix covers
# every row of a drifted install.
S=s21-owners
{
  prompt 'go'
  for i in 1 2 3; do
    hook_block Stop '.claude/hooks/verify-before-stop.sh' 'Verification did not pass (test). Fix failures'
    hook_block Stop '.claude/hooks/verify-before-stop.sh' 'Memory conformance check failed for changes'
  done
  for h in no-absolute-paths validate-frontmatter; do hook_err PostToolUse:Write ".claude/hooks/$h.sh" 127 "/bin/sh: .claude/hooks/$h.sh: No such file or directory"; done
} > "$(session $S)"
run --session=$S
expect_line 'recommended: hook verify-before-stop.sh, owner myspec \(row 1\)$' "one hook, two owners: the myspec prompt"
expect_line 'recommended: hook verify-before-stop.sh, owner project \(row 4\)$' "one hook, two owners: the project prompt"
expect_line 'recommended: the myspec install of this project, owner setup \(rows 2, 3\)$' "two missing hooks: one prompt"
run --session=$S --prompt=1
expect_line '^- Related rows, not covered here: row 4 from the same hook \("hook block: project-verification", owner project\)' "prompt: names the row of the same hook that another prompt holds"

# Hooks with no recorded script: a tool name or a worktree does not split a
# row, and a hook that cannot run is not mixed with one that blocks.
post_block_by() { printf '{"type":"attachment","timestamp":"%s","attachment":{"type":"hook_blocking_error","hookName":"PostToolUse:Edit","toolUseID":"%s","blockingError":{"blockingError":"%s","command":"%s"}}}\n' "$(stamp)" "$1" "$3" "$2"; }
S=s22-unnamed
{
  prompt 'go'
  bash_use a1 "sleep 1"; tool_err a1 'PreToolUse:Bash hook error: loops need a bound'
  bash_use a2 "sleep 1"; tool_err a2 'PreToolUse:Bash hook error: loops need a bound'
  tool_use a3 Monitor; tool_err a3 'PreToolUse:Monitor hook error: loops need a bound'
  for i in 1 2; do hook_err PostToolUse:Edit '' 1 'lint-on-edit.mjs: no payload'; hook_err PostToolUse:Write '' 1 'lint-on-edit.mjs: no payload'; done
  for w in one two; do for i in 1 2; do edit_use "$w$i" "/r/.claude/worktrees/$w/src/a.js"; post_block_by "$w$i" .claude/hooks/lint.sh bad; done; done
  for i in 1 2 3; do edit_use "o$i" "/r/src/a.js"; post_block_by "o$i" .claude/hooks/format.sh ugly; done
} > "$(session $S)"
run --session=$S
expect_line 'hook block: PreToolUse:Bash, PreToolUse:Monitor \| unknown \| 3 \|' "one hook message over two tools: one row"
expect_line 'hook failed \(exit 1\): PostToolUse:Edit, PostToolUse:Write \| unknown \| 4 \|' "one hook failure over two tools: one row"
expect_line 'hook block: lint.sh \| project \| 4 \|' "one file in two worktrees: one row"
expect_line 'recommended: blocks by hooks the transcript does not name' "unnamed hooks that block: one prompt"
expect_line 'recommended: hooks that failed to run' "unnamed hooks that failed: another prompt"
expect_line '^Prompts [0-9a-f]{8} and [0-9a-f]{8} are about the same file: run them one after another' "two hooks on one file: run in sequence"

# Many rows: every one stays in the prompt, the last ones shortened.
S=s23-many
{
  prompt 'go'
  for k in a b c d e f g h i j; do for i in 1 2 3; do bash_use "$k$i" "run-$k"; tool_err "$k$i" $'Exit code 1\n'"tool-$k broke token=abcdef123"; done; done
} > "$(session $S)"
run --session=$S --prompt=10
for k in a b c d e f g h i j; do expect_line "tool-$k broke" "ten rows: tool-$k is in the prompt"; done
expect_line '^- Row 10: repeated Bash error, 3 time\(s\), first at main:j1: ' "ten rows: a shortened row keeps a turn to start from"
if [ "$(grep -c '^- Call:' <<<"$OUTPUT")" -eq 8 ]; then ok; else fail "ten rows: eight in full"; fi
# A hook's detail is masked only here, so the check needs a shortened hook row.
S=s23b-many-hook-rows
{
  prompt 'go'
  for k in a b c d e f g h i; do for i in 1 2 3; do bash_use "$k$i" "run-$k"; tool_err "$k$i" "PreToolUse:Bash hook error: rule-$k password=hunter2hunter2"; done; done
} > "$(session $S)"
run --session=$S --prompt=1
expect_line '^- Row 9: hook block: PreToolUse:Bash, 3 time\(s\).*rule-i password=<redacted>' "a shortened hook row: secrets masked"
expect_no_line 'hunter2' "no secret anywhere in the prompt"
# One error over several tools, each below the threshold, is one row.
S=s23c-tools
{ prompt 'go'; for t in Edit Write mcp__fs__write; do tool_use "t$t" "$t"; tool_err "t$t" 'Disk quota exceeded'; done; } > "$(session $S)"
run --session=$S
expect_line 'repeated Edit, Write, mcp__fs__write error \| unknown \| 3 \|' "one error over three tools: one row that names them"

# A command blocked in the main checkout is another hook than an edit there (#1003).
S=s24-command-in-main
{
  prompt 'go'
  for i in 1 2 3; do
    bash_use "b$i" "make install"; tool_err "b$i" 'BLOCKED: this session chose WORKTREE isolation, but this command is about to run in the main checkout.'
    tool_use "e$i" Edit; tool_err "e$i" 'BLOCKED: this session chose WORKTREE isolation, but the edit targets the main checkout.'
  done
} > "$(session $S)"
run --session=$S
expect_line 'hook block: command-in-main \| myspec \| 3 \| hooks/guard-worktree-context.sh' "a blocked command: guard-worktree-context.sh"
expect_line 'hook block: isolation-mismatch \| myspec \| 3 \| hooks/require-isolation-decision.sh' "a blocked edit: require-isolation-decision.sh"

# ── 9f. what costs much without an error: slow checks, waiting, large contexts ──
# make <out.jsonl> <js>: the js calls msg(id, seconds, calls, context),
# res(id, seconds, text, extra) and done(id, seconds), times from one start.
# shellcheck disable=SC2016 # JavaScript, not an expansion
make() { node -e '
  const fs = require("fs"), out = []
  const T = (s) => new Date(Date.UTC(2026, 8, 27, 8) + s * 1000).toISOString()
  const put = (e) => out.push(JSON.stringify(e))
  const user = (s, text) => put({ type: "user", timestamp: T(s), message: { role: "user", content: text } })
  // One entry per call, as Claude Code writes them; at: seconds per call.
  const msg = (id, at, calls, context = 1000) => calls.forEach(([cid, name, input], i) => put({ type: "assistant", timestamp: T(Array.isArray(at) ? at[i] : at),
    message: { id, role: "assistant", usage: { input_tokens: 0, cache_read_input_tokens: context, output_tokens: 10 }, content: [{ type: "tool_use", id: cid, name, input }] } }))
  const res = (id, s, text = "ok", extra = {}) => put({ type: "user", timestamp: T(s), ...extra, message: { role: "user", content: [{ type: "tool_result", tool_use_id: id, content: text }] } })
  const done = (id, s) => put({ type: "queue-operation", operation: "enqueue", timestamp: T(s), content: `<task-notification>\n<task-id>b1</task-id>\n<tool-use-id>${id}</tool-use-id>\n<status>completed</status>\n</task-notification>` })
  const sh = (command, more) => ["Bash", { command, ...more }]
  user(0, "go")
  eval(process.argv[2])
  fs.writeFileSync(process.argv[1], out.join("\n") + "\n")' "$1" "$2"; }

# Three runs of one check, 8 minutes each: one in the foreground, one in the
# background (its end is the notification), one by a subagent. The arguments
# differ, the check does not.
S=s25-slow-check
make "$(session $S)" '
  msg("m1", 10, [["a", ...sh("cd app && CI=1 npm run test:unit 2>&1 | tail -5")]]); res("a", 490)
  msg("m2", 500, [["b", ...sh("npm run test:unit -- --all", { run_in_background: true })]]); res("b", 501, "running", { toolUseResult: { backgroundTaskId: "b1" } }); done("b", 980)'
make "$(subagent $S w1)" 'msg("m3", 10, [["c", ...sh("npm test")]]); res("c", 490)'
run --session=$S
expect_line '^\| 1 \| slow check: npm test \| project \| 3 \| - \| 24m in 3 runs of 3m or more, slowest 8m \|$' "slow check: one row over main, background and subagent runs"
expect_line 'recommended: checks that are slow and ran again and again, owner project \(row 1\)' "slow check: has a prompt"
run --session=$S --prompt=1
expect_line '^    8m in the background, main:m2: npm run test:unit -- --all$' "slow check prompt: lists the runs"
expect_line 'slowest tests' "slow check prompt: its own task"
expect_no_line 'root-cause-debugging' "slow check prompt: not a bug to debug"

# The batching trap: the calls of one message wait for the message to finish
# and for each other. Here each check ran 1 minute, but the times from its own
# entry to its result are 11, 8, 6 and 4 minutes.
S=s25b-batched
make "$(session $S)" '
  msg("m1", [0, 240, 420, 600], ["a", "b", "c", "d"].map((id) => [id, ...sh("npm test " + id)]))
  res("a", 660); res("b", 720); res("c", 780); res("d", 840)'
run --session=$S
expect_empty "calls that waited for their message and for each other are not slow"

# The same, run one after another: 4 runs of 3.5 minutes are 14 minutes, not 35.
S=s25e-in-a-row
make "$(session $S)" '
  msg("m1", 0, ["a", "b", "c", "d"].map((id) => [id, ...sh("npm test " + id)]))
  res("a", 210); res("b", 420); res("c", 630); res("d", 840)'
run --session=$S
expect_empty "a call starts when the result before it in its message arrived"

# Many slow checks in one session: the 4 that took most time, and a count.
S=s25g-many
make "$(session $S)" '["jest", "mocha", "pytest", "eslint", "phpunit", "tox"].forEach((t, k) => { for (const i of [1, 2, 3]) { const id = t + i, s = k * 5000 + i * 1000; msg("m" + id, s, [[id, ...sh("npx " + t)]]); res(id, s + 500 + k) } })'
run --session=$S
expect_line 'slow check: tox .* 25m in 3 runs' "many slow checks: the longest is listed"
expect_line 'slow check: pytest .*\(2 more slow check\(s\) with less time not listed\)' "many slow checks: the rest is counted"
expect_no_line 'slow check: mocha' "many slow checks: the shortest is left out"

# The notification for a subagent's background call is in the main transcript.
S=s25f-subagent-background
make "$(session $S)" 'for (const i of [1, 2, 3]) { done("a" + i, i * 1000 + 500) }'
make "$(subagent $S w1)" 'for (const i of [1, 2, 3]) { msg("m" + i, i * 1000, [["a" + i, ...sh("npm test", { run_in_background: true })]]); res("a" + i, i * 1000 + 1, "running", { toolUseResult: { backgroundTaskId: "b" } }) }'
run --session=$S
expect_line '^\| 1 \| slow check: npm test \| project \| 3 \| - \| 25m in 3 runs' "a subagent's background check is timed by the main transcript"

# A background call whose end the transcript does not show has no run time.
S=s25c-no-end
make "$(session $S)" 'for (const i of [1, 2, 3]) { msg("m" + i, i * 1000, [["a" + i, ...sh("npm test", { run_in_background: true })]]); res("a" + i, i * 1000 + 600, "running", { toolUseResult: { backgroundTaskId: "b" } }) }'
run --session=$S
expect_empty "a background call with no notification has no run time"

# Not repeated, not a check, or the same call seen twice.
S=s25d-not-slow
make "$(session $S)" '
  for (const i of [1, 2]) { for (const copy of [1, 2]) { msg("m" + i, i * 1000, [["a" + i, ...sh("pytest -q")]]); res("a" + i, i * 1000 + 620) } }
  for (const i of [3, 4, 5]) { msg("m" + i, i * 1000, [["a" + i, ...sh("cat > run.sh <<\"EOF\"\nnpm test\nEOF\ngrep -rn \"npm test; pytest\" docs/test.md && ./import-data")]]); res("a" + i, i * 1000 + 620) }'
run --session=$S
expect_empty "two runs, repeated entries and words that are not run give no row"

# commandKind names a check by fixed words, in any stack, and finds waits.
OUTPUT=$(node --input-type=module -e "
  import { commandKind } from '$HERE/../friction-scan/cost.mjs'
  const want = {
    'pnpm --filter web exec vitest run src': 'vitest', 'npx mocha a.test.ts': 'mocha', './vendor/bin/phpunit --filter X': 'phpunit',
    'docker compose exec -T api vendor/bin/phpstan analyse': 'phpstan', 'python -m pytest tests': 'pytest', 'go test ./...': 'go test',
    './gradlew :app:test': 'gradlew test', 'timeout 600 cargo clippy': 'cargo clippy', 'bundle exec rspec': 'rspec', 'make lint': 'make lint',
    'TZ=UTC bash scripts/run-suites.sh --jobs 4': 'test script', 'git log --grep test': undefined, 'cat vitest.config.js': undefined,
    'npm install': undefined, 'echo \"npm test\"': undefined, 'docker ps': undefined, 'sleep 60; cat x.log': 'wait', 'npm run dev & sleep 8; npx mocha e2e': 'mocha',
    'npm install -D mocha': undefined, 'pnpm add -D vitest': undefined, 'composer require phpunit/phpunit': undefined, 'npx playwright install': undefined,
    'yarn workspace e2e-tests start': undefined, 'pnpm --filter e2e-tests dev': undefined, 'pnpm --filter e2e-tests test': 'pnpm test', 'docker compose exec api npm install mocha': undefined,
    '(cd app && npm test)': 'npm test', 'npm \\\\\n  test': 'npm test', 'for t in a b; do npm test; done': 'npm test', 'if npm test; then echo ok; fi': 'npm test',
    'bash -c \"npm test\"': 'npm test', 'docker compose exec api sh -c \'cd /app && pytest\'': 'pytest', 'echo \"bash -c npm test\"': undefined, 'mvn -q clean verify': 'mvn verify',
    'out=\$(npm test 2>&1)': 'npm test', 'until [ -f x ]; do sleep 2; done': 'wait',
    'gh pr checks 1 --watch': 'wait', 'gh run watch 12': 'wait', 'tail -n 5 -f x.log': 'wait', 'npm start & sleep 2; curl x': undefined, 'git commit -m \"sleep 60\"': undefined,
  }
  for (const [c, w] of Object.entries(want)) { const k = commandKind(c); const got = k.wait ? 'wait' : k.check; if (got !== w) { console.log(c + ': got ' + got + ', want ' + w) } }
  const start = Date.now()
  for (const c of ['<<A\\n' + ' \\n'.repeat(1e5), 'sh -a '.repeat(3e4), 'a-test_'.repeat(3e4)]) { commandKind(c) }
  if (Date.now() - start > 3000) { console.log('slow on a long command') }
" 2>&1)
expect_empty "commandKind names checks and waits"

# 20 turns that each only poll, on a 200k context: 20k units and more each.
S=s26-waiting
POLL='for (let i = 0; i < N; i++) { msg("m" + i, i * 100, [["a" + i, ...sh("sleep 60; cat out.log")]], 200000); res("a" + i, i * 100 + 60) }'
make "$(session $S)" "${POLL/< N/< 20}"
run --session=$S
expect_line '^\| 1 \| turns that only wait \| unknown \| 20 \| - \| 401k cost units to poll\. Most in: main session \(20\) \|$' "waiting turns: row with cost"
run --session=$S --prompt=1
expect_line 'how to wait in one turn' "waiting prompt: its own task"
S=s26b-few
make "$(session $S)" "${POLL/< N/< 19}"
run --session=$S
expect_empty "19 waiting turns: nothing"
S=s26c-cheap
make "$(session $S)" "$(sed 's/200000/20000/;s/< N/< 30/' <<<"$POLL")"
run --session=$S
expect_empty "waiting turns on a small context cost little: nothing"
S=s26d-mixed
make "$(session $S)" 'for (let i = 0; i < 30; i++) { msg("m" + i, i * 100, [["a" + i, ...sh("sleep 60")], ["r" + i, "Read", { file_path: "x" }]], 200000); res("a" + i, i * 100 + 60); res("r" + i, i * 100 + 61) }'
run --session=$S
expect_empty "a turn that also does work does not only wait"

# A subagent that grew from 30k to 290k tokens; one that started large did not grow.
S=s27-large
make "$(session $S)" 'msg("m0", 1, [["z", ...sh("ls")]], 10); res("z", 2); msg("m9", 3, [["y", ...sh("ls")]], 900000)'
make "$(subagent $S big)" '
  msg("s1", 1, [["a", ...sh("git diff main")], ["b", "Read", { file_path: "src/a.ts" }]], 30000); res("a", 2, "x".repeat(48000)); res("b", 3, "x".repeat(20000))
  msg("s2", 4, [["c", ...sh("ls")], ["d", "Read", { file_path: "src/b.ts" }]], 200000); res("c", 5); res("d", 6, [{ type: "text", text: "x".repeat(30000) }])
  msg("s3", 7, [["e", ...sh("ls")]], 290000); res("e", 8)'
meta $S big 'Implement Task 3'
make "$(subagent $S forked)" 'msg("f1", 1, [["g", ...sh("ls")]], 300000); res("g", 2); msg("f2", 3, [["h", ...sh("ls")]], 340000)'
run --session=$S
expect_line '^\| 1 \| subagent context grew by 250k or more \| unknown \| 1 \| - \| Implement Task 3: 30k to 290k tokens in 3 turns\. Largest results: Bash 48k characters, Read 30k characters, Read 20k characters \|$' "large subagent: names the 3 largest results, main and forked contexts do not count"
run --session=$S --prompt=1
expect_line '^      48k characters, subagent:big:s1: git diff main$' "large subagent prompt: the call behind each result"

# ── 9g. a hook the transcript does not name is found by its own text ──
S=s28-named-by-source
mkdir -p "$WORK/.claude/hooks"
# shellcheck disable=SC2016 # literal text, not an expansion
{
  printf '#!/bin/sh\necho "Pushing from protected branch $b is not allowed. Use a feature branch."\n' > "$WORK/.claude/hooks/guard-push.sh"
  printf '#!/bin/sh\necho "ESLint errors in $f - fix before continuing:"\n' > "$WORK/.claude/hooks/lint-edit.sh"
  printf '{"hooks":{"PreToolUse":[{"matcher":"Bash","hooks":[{"type":"command","command":"\\"$CLAUDE_PROJECT_DIR\\"/.claude/hooks/guard-push.sh"}]}],"PostToolUse":[{"matcher":"Edit","hooks":[{"type":"command","command":"bash .claude/hooks/lint-edit.sh"}]}]}}\n' > "$WORK/.claude/settings.json"
}
{
  prompt 'push'
  for i in 1 2 3; do tool_use "p$i" Bash; tool_err "p$i" "PreToolUse:Bash hook error: Pushing from protected branch 'main' is not allowed. Use a feature branch."; done
  for i in 1 2 3; do hook_block PostToolUse:Edit 'command hook 3' "ESLint errors in src/$i.ts - fix before continuing:"; done
  for i in 1 2 3; do tool_use "q$i" Bash; tool_err "q$i" 'PreToolUse:Bash hook error: A message no registered hook holds.'; done
} > "$(session $S)"
run --session=$S
expect_line '^\| [0-9]+ \| hook block: guard-push.sh \| project \| 3 \|' "a PreToolUse denial is named by the registered script that printed it"
expect_line '^\| [0-9]+ \| hook block: lint-edit.sh \| project \| 3 \|' "a label is replaced by the registered script that printed the message"
expect_line '^\| [0-9]+ \| hook block: PreToolUse:Bash \| unknown \| 3 \|' "no match: still unnamed, not guessed"
# Two scripts with the same text: neither is claimed.
cp "$WORK/.claude/hooks/guard-push.sh" "$WORK/.claude/hooks/guard-copy.sh"
printf '{"hooks":{"PreToolUse":[{"hooks":[{"type":"command","command":".claude/hooks/guard-copy.sh"},{"type":"command","command":".claude/hooks/guard-push.sh"}]}]}}\n' > "$WORK/.claude/settings.json"
run --session=$S
expect_no_line 'guard-(push|copy)\.sh' "two scripts with the same text: no name"
# A phrase that many hooks share does not name a script.
rm "$WORK/.claude/hooks/guard-copy.sh"
S=s28b-shared-phrase
{
  prompt 'push'
  for i in 1 2 3; do tool_use "p$i" Bash; tool_err "p$i" "PreToolUse:Bash hook error: Deleting the release tag 'v1' is not allowed. Use a feature branch."; done
} > "$(session $S)"
run --session=$S
expect_line '^\| [0-9]+ \| hook block: PreToolUse:Bash \| unknown \| 3 \|' "a shared phrase names no script"
# An inline command names no script, and its text stays out of every name.
OUTPUT=$(node --input-type=module -e "
  import { nameHooks, blockName } from '$SCRIPT'
  import { commandFor } from '$HERE/../friction-scan/hook-source.mjs'
  const command = 'bash -c \'echo \"Client files may not be edited here\"; exit 2\''
  const message = 'Client files may not be edited here'
  const hooks = [{ event: 'PreToolUse', command, source: command }]
  const [ev] = nameHooks([{ kind: 'hook-block', hookName: 'PreToolUse:Edit', command: '', message }], hooks)
  if (ev.command || blockName(ev) !== 'PreToolUse' || blockName({ ...ev, command }) !== 'PreToolUse') { console.log('leak: ' + blockName(ev) + ' / ' + blockName({ ...ev, command })) }
  const start = Date.now()
  commandFor('x'.repeat(200000), 'PreToolUse', hooks, String)
  if (Date.now() - start > 1000) { console.log('slow on a long line') }
" 2>&1)
expect_empty "inline hooks stay unnamed, a long line is fast"
rm -rf "$WORK/.claude"

# The content-checks message quotes the reasons of other checks.
OUTPUT=$(node --input-type=module -e "
  import { blockName } from '$SCRIPT'
  console.log(blockName({ hookName: 'Stop', command: '', message: 'Content checks failed for files this session wrote. Fix these before stopping:\n\nFrontmatter issue in docs/a.md\n---\nx.md contains absolute homedir paths\n---\ntech-spec.md is missing a valid \"## Reuse audit\" section' }))
" 2>&1)
expect_line '^content-checks$' "a content-checks block is not named after a reason it quotes"

# ── 10. the signature table matches the hook sources ──
# A hook's messages may live in the modules it sources: verify-before-stop.sh
# is a shim over lib/stop-gate/, and the three content gates print the
# reasons lib/content-checks.sh builds (#263).
OUTPUT=$(node --input-type=module -e "
  import { HOOK_SIGNATURES, MYSPEC_HOOKS } from '$SCRIPT'
  import { readFileSync, existsSync, readdirSync, statSync } from 'node:fs'
  const modules = {
    'verify-before-stop.sh': '$HERE/../stop-gate',
    'no-absolute-paths.sh': '$HERE/../content-checks.sh',
    'validate-frontmatter.sh': '$HERE/../content-checks.sh',
    'require-reuse-audit.sh': '$HERE/../content-checks.sh',
  }
  const sources = (p) => statSync(p).isDirectory() ? readdirSync(p).map((f) => readFileSync(p + '/' + f, 'utf8')) : [readFileSync(p, 'utf8')]
  const text = (h) => [readFileSync('$HOOKS_DIR/' + h, 'utf8')]
    .concat(modules[h] ? sources(modules[h]) : []).join('\\n')
  for (const s of HOOK_SIGNATURES) {
    const src = '$HOOKS_DIR/' + s.hook
    if (!existsSync(src)) { console.log('missing hook ' + s.hook); continue }
    if (!text(s.hook).includes(s.match)) { console.log('stale signature ' + s.id) }
    // A fragment that another hook prints too names the wrong hook (#1003).
    for (const h of MYSPEC_HOOKS) { if (h !== s.hook && readFileSync('$HOOKS_DIR/' + h, 'utf8').includes(s.match)) { console.log(s.id + ' is also in ' + h) } }
  }
  for (const h of MYSPEC_HOOKS) {
    if (!existsSync('$HOOKS_DIR/' + h)) { console.log('unknown hook ' + h) }
  }
" 2>&1)
expect_empty "every signature is a literal substring of its hook, and of no other"
OUTPUT=$(cd "$HOOKS_DIR" && for h in *.sh; do grep -q "'$h'" "$SCRIPT" || echo "not in MYSPEC_HOOKS: $h"; done)
expect_empty "every shipped hook is in MYSPEC_HOOKS"
# The user-facing part of docs/friction-report.md shows real rows, so every
# hook it names is one the scanner knows. The maintainer section may name
# retired hooks as history.
DOC="$HERE/../../docs/friction-report.md"
OUTPUT=$(sed '/^## For maintainers/,$d' "$DOC" | grep -oE '[a-z0-9-]+\.sh' | sort -u | while read -r h; do grep -q "'$h'" "$SCRIPT" || echo "friction-report.md names a hook not in MYSPEC_HOOKS: $h"; done)
expect_empty "friction-report.md example rows name only known hooks"

printf 'friction-scan: %d passed, %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
