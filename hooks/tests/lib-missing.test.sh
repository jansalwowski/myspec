#!/usr/bin/env bash
# Regression fixture: a hook that cannot find its lib says so (#262 review).
#
# Since 3.0 every hook finds hook-core.sh under CLAUDE_PLUGIN_ROOT, which the
# harness exports to a hook the plugin's hooks.json declares. A hook started
# without it (a stale copy wired in .claude/settings.json, a harness that
# substitutes the variable in the command but does not export it) must not
# approve in silence, as the first 3.0 draft did: a PreToolUse hook (the
# guards and, since #263, the three content gates) denies with a reason
# naming the variable and /myspec:update, a PostToolUse or SessionEnd hook,
# which cannot deny, prints the same line to stderr and exits 0, and the Stop
# hook blocks once (verify-before-stop-regression covers that one). With the
# variable pointing at a plugin whose lib/ exists, every hook runs as before.
#
# Usage: lib-missing.test.sh

set -uo pipefail

HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
PLUGIN=$(cd "$HERE/../.." && pwd)

ROOT=$(cd "$(mktemp -d)" && pwd -P)
REPO="$ROOT/repo"
trap 'rm -rf "$ROOT"' EXIT
mkdir -p "$REPO/src"
git init -q -b main "$REPO"
printf '{"aiDir":".ai","frameworkVersion":"3.0.0"}\n' > "$REPO/.myspec.json"

PASS=0
FAIL=0
ok()   { PASS=$((PASS + 1)); }
fail() { FAIL=$((FAIL + 1)); printf 'FAIL  %s\n' "$1" >&2; }

payload() {  # payload <hook> -> a payload that reaches the lib lookup
  case "$1" in
    guard-worktree-context) jq -cn --arg c "$REPO" '{tool_name: "Bash", tool_input: {command: "git push"}, cwd: $c, session_id: "lm-1"}' ;;
    *) jq -cn --arg f "$REPO/src/a.ts" --arg c "$REPO" '{tool_name: "Write", tool_input: {file_path: $f, content: "x"}, cwd: $c, session_id: "lm-1", transcript_path: "/nonexistent"}' ;;
  esac
}

# Payloads go in from a file, not a pipe: a hook that exits before reading
# stdin (mark-code-changed without its lib) closes the pipe under the writer,
# and on Linux the writer's SIGPIPE (141) became the pipeline's status under
# pipefail. The hook's own exit status is unaffected.
# run_without <hook>: sets OUT, ERR and STATUS from a run with the variable unset.
run_without() {
  payload "$1" > "$ROOT/payload.json"
  OUT=$(env -u CLAUDE_PLUGIN_ROOT bash "$PLUGIN/hooks/$1.sh" < "$ROOT/payload.json" 2>"$ROOT/err"); STATUS=$?
  ERR=$(cat "$ROOT/err")
}

for hook in guard-worktree-context require-isolation-decision validate-frontmatter no-absolute-paths require-reuse-audit; do
  run_without "$hook"
  [ "$STATUS" -eq 0 ] && ok || fail "$hook: exits 0 without the variable (got $STATUS)"
  [ "$(printf '%s' "$OUT" | jq -r '.hookSpecificOutput.permissionDecision' 2>/dev/null)" = deny ] && ok || fail "$hook: denies without the variable (got: ${OUT:0:160})"
  [ "$(printf '%s' "$OUT" | jq -r 'has("decision") or has("reason")' 2>/dev/null)" = false ] && ok || fail "$hook: carries no legacy decision/reason pair (dropped with the 3.0 host floor)"
  R=$(printf '%s' "$OUT" | jq -r '.hookSpecificOutput.permissionDecisionReason' 2>/dev/null)
  grep -qF 'CLAUDE_PLUGIN_ROOT' <<< "$R" && ok || fail "$hook: the reason names the variable"
  grep -qF 'unset' <<< "$R" && ok || fail "$hook: the reason says the variable is unset"
  grep -qF '/myspec:update' <<< "$R" && ok || fail "$hook: the reason names the repair"
  grep -qF 'myspec lib missing' <<< "$ERR" && ok || fail "$hook: the line also goes to stderr"
done

# The one PostToolUse hook left since #263 cannot deny: the line goes to stderr.
run_without mark-code-changed
[ "$STATUS" -eq 0 ] && ok || fail "mark-code-changed: exits 0 without the variable (got $STATUS)"
[ -z "$OUT" ] && ok || fail "mark-code-changed: a PostToolUse hook prints no decision without the variable (got: ${OUT:0:160})"
grep -qF 'CLAUDE_PLUGIN_ROOT is unset' <<< "$ERR" && ok || fail "mark-code-changed: stderr names the unset variable (got: ${ERR:0:160})"
grep -qF '/myspec:update' <<< "$ERR" && ok || fail "mark-code-changed: stderr names the repair"

# SessionEnd closes its own streams before doing anything, so the line has to
# come first or it could never be seen.
run_without record-session-metrics
[ "$STATUS" -eq 0 ] && ok || fail "record-session-metrics: exits 0 without the variable"
[ -z "$OUT" ] && ok || fail "record-session-metrics: prints nothing to stdout without the variable"
grep -qF 'CLAUDE_PLUGIN_ROOT is unset' <<< "$ERR" && ok || fail "record-session-metrics: stderr names the unset variable before the streams close (got: ${ERR:0:160})"
grep -qF '/myspec:update' <<< "$ERR" && ok || fail "record-session-metrics: stderr names the repair"

# SessionStart cannot block either: stderr, nothing on stdout.
run_without housekeep-nudge
[ "$STATUS" -eq 0 ] && ok || fail "housekeep-nudge: exits 0 without the variable"
[ -z "$OUT" ] && ok || fail "housekeep-nudge: prints nothing to stdout without the variable"
grep -qF 'CLAUDE_PLUGIN_ROOT is unset' <<< "$ERR" && ok || fail "housekeep-nudge: stderr names the unset variable (got: ${ERR:0:160})"
grep -qF '/myspec:update' <<< "$ERR" && ok || fail "housekeep-nudge: stderr names the repair"

run_without watch-slow-checks
[ "$STATUS" -eq 0 ] && ok || fail "watch-slow-checks: exits 0 without the variable"
[ -z "$OUT" ] && ok || fail "watch-slow-checks: prints nothing to stdout without the variable"
grep -qF 'CLAUDE_PLUGIN_ROOT is unset' <<< "$ERR" && ok || fail "watch-slow-checks: stderr names the unset variable (got: ${ERR:0:160})"
grep -qF '/myspec:update' <<< "$ERR" && ok || fail "watch-slow-checks: stderr names the repair"

run_without warn-missing-tools
[ "$STATUS" -eq 0 ] && ok || fail "warn-missing-tools: exits 0 without the variable"
[ -z "$OUT" ] && ok || fail "warn-missing-tools: prints nothing to stdout without the variable"
grep -qF 'CLAUDE_PLUGIN_ROOT is unset' <<< "$ERR" && ok || fail "warn-missing-tools: stderr names the unset variable (got: ${ERR:0:160})"
grep -qF '/myspec:update' <<< "$ERR" && ok || fail "warn-missing-tools: stderr names the repair"

# A set variable whose lib/ lacks hook-core.sh is the same condition, and the
# reason names the root that was looked under.
mkdir -p "$ROOT/empty-plugin/lib"
payload require-isolation-decision > "$ROOT/payload.json"
OUT=$(CLAUDE_PLUGIN_ROOT="$ROOT/empty-plugin" bash "$PLUGIN/hooks/require-isolation-decision.sh" < "$ROOT/payload.json" 2>/dev/null)
[ "$(printf '%s' "$OUT" | jq -r '.hookSpecificOutput.permissionDecision' 2>/dev/null)" = deny ] && ok || fail "a plugin root without lib/hook-core.sh denies"
grep -qF "$ROOT/empty-plugin" <<< "$(printf '%s' "$OUT" | jq -r '.hookSpecificOutput.permissionDecisionReason')" && ok || fail "the reason names the root it looked under"

# hook-core.sh present but the content checks' own libs missing (PR #274
# review): the three content gates deny and name each missing file, rather
# than approve in silence.
mkdir -p "$ROOT/partial-plugin/lib"
cp "$PLUGIN/lib/hook-core.sh" "$PLUGIN/lib/glob-regex.sh" "$ROOT/partial-plugin/lib/"
for hook in validate-frontmatter no-absolute-paths require-reuse-audit; do
  jq -cn --arg f "$REPO/.ai/features/x/tech-spec.md" --arg c "$REPO" '{tool_name: "Write", tool_input: {file_path: $f, content: "/Users/alice/x"}, cwd: $c}' > "$ROOT/payload.json"
  OUT=$(CLAUDE_PLUGIN_ROOT="$ROOT/partial-plugin" bash "$PLUGIN/hooks/$hook.sh" < "$ROOT/payload.json" 2>"$ROOT/err")
  [ "$(printf '%s' "$OUT" | jq -r '.hookSpecificOutput.permissionDecision' 2>/dev/null)" = deny ] && ok || fail "$hook: denies when content-checks.sh is missing (got: ${OUT:0:160})"
  R=$(printf '%s' "$OUT" | jq -r '.hookSpecificOutput.permissionDecisionReason' 2>/dev/null)
  grep -qF 'content-checks.sh, markdown-section-check.sh' <<< "$R" && ok || fail "$hook: the reason names each missing file (got: ${R:0:160})"
  grep -qF '/myspec:update' <<< "$R" && ok || fail "$hook: the reason names the repair"
  grep -qF 'myspec lib missing' "$ROOT/err" && ok || fail "$hook: the line also goes to stderr"
done

# The deny is built in bash, not by jq (#829): it runs before hook-core.sh,
# so it escapes the one part that varies, the plugin root, itself. A root
# holding a quote, a backslash and a tab must still give valid JSON that
# names it, and a jq shim first on PATH must see no call that builds JSON.
REAL_JQ=$(command -v jq)
mkdir -p "$ROOT/shim"
printf '#!/bin/sh\nprintf "%%s\\n" "$*" >> "%s/jq-calls"\nexec "%s" "$@"\n' "$ROOT" "$REAL_JQ" > "$ROOT/shim/jq"
chmod +x "$ROOT/shim/jq"
ODD="$ROOT/odd \"q\" b\\s"$'\t'"t"
ODD_SHOWN="$ROOT/odd \"q\" b\\s t"
mkdir -p "$ODD/lib"
built_by_jq() { grep -qE '^-[a-zA-Z]*n' "$ROOT/jq-calls" 2>/dev/null; }
for hook in guard-worktree-context require-isolation-decision validate-frontmatter no-absolute-paths require-reuse-audit; do
  payload "$hook" > "$ROOT/payload.json"
  rm -f "$ROOT/jq-calls"
  OUT=$(PATH="$ROOT/shim:$PATH" CLAUDE_PLUGIN_ROOT="$ODD" bash "$PLUGIN/hooks/$hook.sh" < "$ROOT/payload.json" 2>/dev/null)
  [ "$(printf '%s' "$OUT" | jq -r '.hookSpecificOutput.permissionDecision' 2>/dev/null)" = deny ] && ok || fail "$hook: a root with a quote, a backslash and a tab still denies with valid JSON (got: ${OUT:0:200})"
  grep -qF "$ODD_SHOWN" <<< "$(printf '%s' "$OUT" | jq -r '.hookSpecificOutput.permissionDecisionReason' 2>/dev/null)" && ok || fail "$hook: the reason names that root, its tab shown as a space (got: ${OUT:0:200})"
  built_by_jq && fail "$hook: the deny is built without jq (jq calls: $(tr '\n' ';' < "$ROOT/jq-calls"))" || ok
done
mkdir -p "$ODD/partial/lib"
cp "$PLUGIN/lib/hook-core.sh" "$PLUGIN/lib/glob-regex.sh" "$ODD/partial/lib/"
for hook in validate-frontmatter no-absolute-paths require-reuse-audit guard-public-posts; do
  case "$hook" in
    guard-public-posts) jq -cn --arg c "$REPO" '{tool_name: "Bash", tool_input: {command: "gh pr comment 1 --body x"}, cwd: $c}' ;;
    *) jq -cn --arg f "$REPO/.ai/features/x/tech-spec.md" --arg c "$REPO" '{tool_name: "Write", tool_input: {file_path: $f, content: "x"}, cwd: $c}' ;;
  esac > "$ROOT/payload.json"
  rm -f "$ROOT/jq-calls"
  OUT=$(PATH="$ROOT/shim:$PATH" CLAUDE_PLUGIN_ROOT="$ODD/partial" bash "$PLUGIN/hooks/$hook.sh" < "$ROOT/payload.json" 2>/dev/null)
  [ "$(printf '%s' "$OUT" | jq -r '.hookSpecificOutput.permissionDecision' 2>/dev/null)" = deny ] && ok || fail "$hook: a missing lib under that root still denies with valid JSON (got: ${OUT:0:200})"
  grep -qF "$ODD_SHOWN/partial" <<< "$(printf '%s' "$OUT" | jq -r '.hookSpecificOutput.permissionDecisionReason' 2>/dev/null)" && ok || fail "$hook: the reason names that root (got: ${OUT:0:200})"
  built_by_jq && fail "$hook: the missing-lib deny is built without jq (jq calls: $(tr '\n' ';' < "$ROOT/jq-calls"))" || ok
done
rm -f "$ROOT/jq-calls"
OUT=$(printf '{"session_id":"lm-1","cwd":"%s"}' "$REPO" | PATH="$ROOT/shim:$PATH" CLAUDE_PLUGIN_ROOT="$ODD" bash "$PLUGIN/hooks/verify-before-stop.sh" 2>/dev/null)
[ "$(printf '%s' "$OUT" | jq -r '.decision' 2>/dev/null)" = block ] && ok || fail "verify-before-stop: a root with a quote, a backslash and a tab still blocks with valid JSON (got: ${OUT:0:200})"
grep -qF "$ODD_SHOWN" <<< "$(printf '%s' "$OUT" | jq -r '.reason' 2>/dev/null)" && ok || fail "verify-before-stop: the reason names that root (got: ${OUT:0:200})"
built_by_jq && fail "verify-before-stop: the block is built without jq (jq calls: $(tr '\n' ';' < "$ROOT/jq-calls"))" || ok
# The escape works on bytes, whatever the caller's locale: in Shift_JIS the
# byte 0x5C (a backslash) can be the second half of a character, and an
# escape run in that locale skipped it (PR #837 review).
sjis=$(locale -a 2>/dev/null | grep -iE '^ja_JP\.(SJIS|Shift_JIS)$' | head -1)
if [ -n "$sjis" ]; then
  SJ="$ROOT/sj"$'\x95\x5c'
  mkdir -p "$SJ/lib"
  for hook in validate-frontmatter verify-before-stop; do
    OUT=$(printf '{"session_id":"lm-1","cwd":"%s"}' "$REPO" | LC_ALL=$sjis CLAUDE_PLUGIN_ROOT="$SJ" bash "$PLUGIN/hooks/$hook.sh" 2>/dev/null)
    printf '%s' "$OUT" | jq -e . >/dev/null 2>&1 && ok || fail "$hook: a root with byte 0x5C inside a Shift_JIS character gives valid JSON in that locale (got: ${OUT:0:240})"
  done
fi

# With the variable set to the plugin, the same payloads reach the hook's own
# logic: the isolation gate asks, the Bash guard allows a push with no decision.
payload require-isolation-decision > "$ROOT/payload.json"
OUT=$(CLAUDE_PLUGIN_ROOT="$PLUGIN" bash "$PLUGIN/hooks/require-isolation-decision.sh" < "$ROOT/payload.json" 2>/dev/null)
grep -qF 'no work-isolation decision' <<< "$OUT" && ok || fail "with the variable set the isolation hook runs its own gate (got: ${OUT:0:160})"
grep -qF 'myspec lib missing' <<< "$OUT" && fail "with the variable set no lib-missing reason is printed" || ok

printf '\n%d passed, %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
