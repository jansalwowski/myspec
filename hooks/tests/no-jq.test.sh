#!/usr/bin/env bash
# The hooks without jq (#830). With Node.js 18 or later and no jq, the hooks
# that read JSON through lib/hook-core.sh (payload_parse, proposed_content,
# json_strings, read_setting) keep working: each of their suites runs again
# here with jq hidden from the hook (lib/tests/hide-jq.sh) and must pass as it
# does with jq. The hooks still on jq exit 0 without it, as before. With
# neither tool, or with a node older than 18, every hook exits 0 and prints
# nothing.
#
# Usage: no-jq.test.sh

set -uo pipefail

HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
PLUGIN=$(cd "$HERE/../.." && pwd)
# shellcheck source=lib/tests/hide-jq.sh
. "$PLUGIN/lib/tests/hide-jq.sh"
command -v node >/dev/null 2>&1 || { echo "FATAL: the suite needs node" >&2; exit 1; }
[ -n "$REAL_JQ" ] || { echo "FATAL: the suite needs jq to check the output" >&2; exit 1; }

PASS=0
FAIL=0
ok()   { PASS=$((PASS + 1)); }
fail() { FAIL=$((FAIL + 1)); printf 'FAIL  %s\n' "$1" >&2; }

ROOT=$(cd "$(mktemp -d "${TMPDIR:-/tmp}/no-jq.XXXXXX")" && pwd -P)
trap 'rm -rf "$ROOT"' EXIT
NO_JQ=$(path_without_jq "$ROOT/nojq")
PATH="$NO_JQ" bash -c 'type -P jq' >/dev/null 2>&1 && fail "fixture: jq still on the no-jq PATH"

# --- the converted hooks: their suites, again without jq ------------------------

# Side by side: without jq, guard-worktree-context's suite alone takes minutes.
SUITES="hooks/tests/no-absolute-paths hooks/tests/validate-frontmatter-regression hooks/tests/require-reuse-audit
  hooks/tests/guard-public-posts hooks/tests/record-session-metrics hooks/tests/require-isolation-decision
  hooks/tests/guard-worktree-context lib/tests/set-isolation"
for suite in $SUITES; do
  (MYSPEC_TEST_NO_JQ_PATH="$NO_JQ" TZ=UTC bash "$PLUGIN/$suite.test.sh" > "$ROOT/${suite##*/}.log" 2>&1
   printf '%s\n' "$?" > "$ROOT/${suite##*/}.rc") &
done
wait
for suite in $SUITES; do
  rc=$(cat "$ROOT/${suite##*/}.rc" 2>/dev/null || echo none)
  if [ "$rc" = 0 ]; then
    ok
  else
    fail "$suite without jq (exit $rc):
$(grep -E '^FAIL|passed' "$ROOT/${suite##*/}.log" | head -20)"
  fi
done

# --- every hook: no reader, no word ---------------------------------------------

REPO="$ROOT/repo"
git init -q -b main "$REPO"
printf '{"aiDir":".ai"}\n' > "$REPO/.myspec.json"
mkdir -p "$REPO/docs"
# A Write each content hook denies with a reader, and a gh post the public-post
# guard denies, so a hook that ran would print.
# shellcheck disable=SC2016 # literal $ text, not an expansion
WRITE=$("$REAL_JQ" -nc --arg c "$REPO" --arg f "$REPO/docs/a.md" \
  '{session_id: "s1", cwd: $c, hook_event_name: "PreToolUse", tool_name: "Write", tool_input: {file_path: $f, content: "see /Users/jdoe/work\n"}}')
# shellcheck disable=SC2016 # literal $ text, not an expansion
BASHCALL=$("$REAL_JQ" -nc --arg c "$REPO" \
  '{session_id: "s1", cwd: $c, hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: {command: "gh issue create -R pub/tool --title x --body /Users/jdoe/x"}}')

# A node older than 18, and a PATH with neither tool.
mkdir -p "$ROOT/oldnode"
# shellcheck disable=SC2016 # literal $ text, not an expansion
printf '#!/bin/sh\n[ "$1" = --version ] && echo v16.20.2 && exit 0\nexit 1\n' > "$ROOT/oldnode/node"
chmod +x "$ROOT/oldnode/node"
NONODE=$(path_without_jq "$ROOT/nonode" "$PATH" node)
PATH="$NONODE" bash -c 'type -P node' >/dev/null 2>&1 && fail "fixture: node still on the PATH without node"

# The control: with node and no jq, the content hook and the post guard deny.
run() {  # run <PATH> <hook> <payload> -> OUT, RC
  OUT=$(cd "$REPO" && printf '%s' "$3" | PATH="$1" CLAUDE_PLUGIN_ROOT="$PLUGIN" CLAUDE_PROJECT_DIR="$REPO" bash "$PLUGIN/hooks/$2.sh" 2>/dev/null)
  RC=$?
}
run "$NO_JQ" no-absolute-paths "$WRITE"
[ "$(printf '%s' "$OUT" | "$REAL_JQ" -r '.hookSpecificOutput.permissionDecision' 2>/dev/null)" = deny ] && ok \
  || fail "control: no-absolute-paths denies with node and no jq (got $RC: $OUT)"

for hook in no-absolute-paths validate-frontmatter require-reuse-audit require-isolation-decision guard-worktree-context guard-public-posts mark-code-changed housekeep-nudge record-session-metrics; do
  case "$hook" in guard-*|mark-*) p="$BASHCALL" ;; *) p="$WRITE" ;; esac
  for setup in "oldnode:$ROOT/oldnode:$NO_JQ" "none:$NONODE"; do
    run "${setup#*:}" "$hook" "$p"
    [ "$RC" -eq 0 ] && [ -z "$OUT" ] && ok || fail "$hook with ${setup%%:*}: exits 0 and prints nothing (got $RC: $OUT)"
  done
done

# With node and no jq, the isolation guards ask for a decision: a Write of a
# source file, and a Bash write to one (gate C, which runs the Write guard).
# shellcheck disable=SC2016 # literal $ text, not an expansion
BASHWRITE=$("$REAL_JQ" -nc --arg c "$REPO" \
  '{session_id: "s1", cwd: $c, hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: {command: "echo x > src/a.js"}}')
for hp in "require-isolation-decision:$WRITE" "guard-worktree-context:$BASHWRITE"; do
  run "$NO_JQ" "${hp%%:*}" "${hp#*:}"
  printf '%s' "$OUT" | "$REAL_JQ" -e '.hookSpecificOutput.permissionDecision == "deny" and (.hookSpecificOutput.permissionDecisionReason | test("no work-isolation decision"))' >/dev/null 2>&1 \
    && ok || fail "${hp%%:*} with node and no jq: asks for the isolation decision (got $RC: $OUT)"
done

# The hooks still on jq stay off with node alone: exit 0, nothing printed.
for hook in mark-code-changed housekeep-nudge; do
  case "$hook" in guard-*|mark-*) p="$BASHCALL" ;; *) p="$WRITE" ;; esac
  run "$NO_JQ" "$hook" "$p"
  [ "$RC" -eq 0 ] && [ -z "$OUT" ] && ok || fail "$hook with node and no jq: still off, exits 0 and prints nothing (got $RC: $OUT)"
done
# The Stop hook approves, as it does without jq.
run "$NO_JQ" verify-before-stop '{"session_id":"s1","hook_event_name":"Stop"}'
[ "$OUT" = '{"decision": "approve"}' ] && ok || fail "verify-before-stop with node and no jq: approves (got $RC: $OUT)"

printf '\n%d passed, %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
