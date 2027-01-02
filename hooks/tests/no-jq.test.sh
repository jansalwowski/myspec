#!/usr/bin/env bash
# The hooks without jq (#830). With Node.js 18 or later and no jq, the hooks
# that read JSON through lib/hook-core.sh (payload_parse, json_tool and the
# readers built on it) keep working: each of their suites runs again here
# with jq hidden from the hook (lib/tests/hide-jq.sh) and must pass as it
# does with jq. With neither tool, or with a node older than 18, every hook
# exits 0 and prints nothing, and the Stop hook approves.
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
# The stop gate's and mark-code-changed's suites run in no-jq-stop-gate.test.sh
# and no-jq-mark-code-changed.test.sh, so CI runs the three side by side.
suites_without_jq "$PLUGIN" "$ROOT" "$NO_JQ" hooks/tests/record-session-metrics \
  hooks/tests/watch-slow-checks \
  hooks/tests/no-absolute-paths hooks/tests/validate-frontmatter-regression hooks/tests/require-reuse-audit \
  hooks/tests/guard-public-posts hooks/tests/require-isolation-decision \
  hooks/tests/guard-worktree-context lib/tests/set-isolation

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
  '{session_id: "s1", cwd: $c, duration_ms: 400000, hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: {command: "gh issue create -R pub/tool --title x --body /Users/jdoe/x"}}')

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

for hook in no-absolute-paths validate-frontmatter require-reuse-audit require-isolation-decision guard-worktree-context guard-public-posts mark-code-changed housekeep-nudge record-session-metrics watch-slow-checks; do
  case "$hook" in guard-*|mark-*|watch-*) p="$BASHCALL" ;; *) p="$WRITE" ;; esac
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

# A session kept in the .jsonl format (deprecated) can be read only with jq.
# Without jq it is left alone: the isolation guards do nothing for it, and
# set-isolation.sh and session-event.sh append refuse to write beside it, so
# no decision contradicts the one the .jsonl records.
LEGACY_DIR="$REPO/.claude/state/sessions"
mkdir -p "$LEGACY_DIR"
printf '{"t":"isolation","mode":"worktree","path":"%s","note":"","at":%s}\n' "$ROOT" "$(date +%s)" > "$LEGACY_DIR/legacy1.jsonl"
# A branch op in the main checkout: gate A, which the guard judges itself.
# shellcheck disable=SC2016 # literal $ text, not an expansion
GITCO=$("$REAL_JQ" -nc --arg c "$REPO" \
  '{session_id: "s1", cwd: $c, hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: {command: "git checkout -b feat"}}')
for hp in "require-isolation-decision:$WRITE" "guard-worktree-context:$BASHWRITE" "guard-worktree-context:$GITCO"; do
  run "$NO_JQ" "${hp%%:*}" "$(printf '%s' "${hp#*:}" | "$REAL_JQ" -c '.session_id = "legacy1"')"
  [ "$RC" -eq 0 ] && [ -z "$OUT" ] && ok \
    || fail "${hp%%:*} with node and no jq, a .jsonl session: does nothing (got $RC: $OUT)"
done
OUT=$(cd "$REPO" && PATH="$NO_JQ" bash "$PLUGIN/lib/set-isolation.sh" legacy1 develop "flip" 2>&1)
RC=$?
[ "$RC" -eq 1 ] && [[ "$OUT" == *"only jq reads"* ]] && ok \
  || fail "set-isolation.sh with no jq, a .jsonl session: refuses and names jq (got $RC: $OUT)"
[ ! -e "$LEGACY_DIR/legacy1.tsv" ] && ok || fail "set-isolation.sh with no jq, a .jsonl session: writes no .tsv beside it"
# With a .tsv beside the .jsonl too (a session open across the upgrade).
: > "$LEGACY_DIR/legacy1.tsv"
OUT=$(cd "$REPO" && PATH="$NO_JQ" bash "$PLUGIN/lib/session-event.sh" append legacy1 isolation mode=develop path= note=x 2>&1)
RC=$?
[ "$RC" -eq 1 ] && [ ! -s "$LEGACY_DIR/legacy1.tsv" ] && ok \
  || fail "session-event.sh append with no jq, a .jsonl and a .tsv session: refuses (got $RC: $OUT)"
OUT=$(cd "$REPO" && PATH="$NO_JQ" bash "$PLUGIN/lib/set-isolation.sh" --reset legacy1 2>&1)
RC=$?
[ "$RC" -eq 1 ] && [ ! -s "$LEGACY_DIR/legacy1.tsv" ] && ok \
  || fail "set-isolation.sh --reset with no jq, a .jsonl session: refuses (got $RC: $OUT)"
rm -f "$LEGACY_DIR/legacy1.jsonl" "$LEGACY_DIR/legacy1.tsv"

# Without jq, a lib that lacks a file the node reader needs: each PreToolUse
# hook denies with "myspec lib missing" naming it, as for hook-core.sh, and
# does not let the call through unchecked. A node older than 18 stays silent.
# shellcheck disable=SC2016 # a jq program
SPECWRITE=$(printf '%s' "$WRITE" | "$REAL_JQ" -c --arg f "$REPO/.ai/features/x/tech-spec.md" '.tool_input.file_path = $f')
for gone in json-read.mjs tool-check.sh; do
  PART="$ROOT/part-${gone%%.*}"
  mkdir -p "$PART"
  cp -R "$PLUGIN/hooks" "$PLUGIN/lib" "$PART/"
  rm -f "$PART/lib/$gone"
  for hook in no-absolute-paths validate-frontmatter require-reuse-audit require-isolation-decision guard-worktree-context guard-public-posts; do
    case "$hook" in guard-*) p="$BASHCALL" ;; require-reuse-audit) p="$SPECWRITE" ;; *) p="$WRITE" ;; esac
    OUT=$(cd "$REPO" && printf '%s' "$p" | PATH="$NO_JQ" CLAUDE_PLUGIN_ROOT="$PART" CLAUDE_PROJECT_DIR="$REPO" bash "$PART/hooks/$hook.sh" 2>/dev/null)
    # shellcheck disable=SC2016 # a jq program
    printf '%s' "$OUT" | "$REAL_JQ" -e --arg g "$gone" '.hookSpecificOutput.permissionDecision == "deny"
        and (.hookSpecificOutput.permissionDecisionReason | startswith("myspec lib missing: " + $g))' >/dev/null 2>&1 \
      && ok || fail "$hook with node, no jq and no lib/$gone: denies naming it (got: $OUT)"
    OUT=$(cd "$REPO" && printf '%s' "$p" | PATH="$ROOT/oldnode:$NO_JQ" CLAUDE_PLUGIN_ROOT="$PART" CLAUDE_PROJECT_DIR="$REPO" bash "$PART/hooks/$hook.sh" 2>/dev/null)
    [ -z "$OUT" ] && ok || fail "$hook with node 16, no jq and no lib/$gone: prints nothing (got: $OUT)"
  done
done

# With node and no jq, a code write arms the stop gate and a failing required
# check blocks the stop: mark-code-changed records it, verify-before-stop runs it.
mkdir -p "$REPO/src" "$REPO/.claude"
printf '{"checks":[{"name":"red","command":"exit 1","required":true}]}\n' > "$REPO/.claude/verification.json"
printf '.claude/state/\n' > "$REPO/.gitignore"
# Committed: a change under .claude/ would run the setup checks instead.
git -C "$REPO" add -A && git -C "$REPO" -c user.name=t -c user.email=t@t commit -q -m setup
echo x > "$REPO/src/a.js"
# shellcheck disable=SC2016 # literal $ text, not an expansion
POSTWRITE=$("$REAL_JQ" -nc --arg c "$REPO" --arg f "$REPO/src/a.js" \
  '{session_id: "s2", cwd: $c, hook_event_name: "PostToolUse", tool_name: "Write", tool_input: {file_path: $f, content: "x\n"}}')
run "$NO_JQ" mark-code-changed "$POSTWRITE"
[ "$RC" -eq 0 ] && ok || fail "mark-code-changed with node and no jq: exits 0 (got $RC: $OUT)"
# shellcheck disable=SC2016 # literal $ text, not an expansion
STOP=$("$REAL_JQ" -nc --arg c "$REPO" '{session_id: "s2", cwd: $c, hook_event_name: "Stop", stop_hook_active: false}')
run "$NO_JQ" verify-before-stop "$STOP"
printf '%s' "$OUT" | "$REAL_JQ" -e '.decision == "block" and (.reason | test("red"))' >/dev/null 2>&1 \
  && ok || fail "verify-before-stop with node and no jq: a failing check blocks (got $RC: $OUT)"
# With neither tool, or an old node, the Stop hook approves.
for setup in "oldnode:$ROOT/oldnode:$NO_JQ" "none:$NONODE"; do
  run "${setup#*:}" verify-before-stop "$STOP"
  [ "$OUT" = '{"decision": "approve"}' ] && ok || fail "verify-before-stop with ${setup%%:*}: approves (got $RC: $OUT)"
done

# A session kept in the .jsonl format, without jq: mark-code-changed writes
# nothing beside it and the Stop hook approves (session_needs_jq).
printf '{"t":"write","root":"%s","rel":"src/a.js","kind":"code","at":%s}\n' "$REPO" "$(date +%s)" > "$LEGACY_DIR/legacy2.jsonl"
run "$NO_JQ" mark-code-changed "$(printf '%s' "$POSTWRITE" | "$REAL_JQ" -c '.session_id = "legacy2"')"
[ "$RC" -eq 0 ] && [ ! -e "$LEGACY_DIR/legacy2.tsv" ] && ok \
  || fail "mark-code-changed with node and no jq, a .jsonl session: writes no .tsv beside it (got $RC: $OUT)"
# With a .tsv beside it that holds a code write (a session open across the
# upgrade): without jq the gate would see only that write.
printf 'write\t%s\troot=%s\trel=src/a.js\tkind=code\t.\n' "$(date +%s)" "$REPO" > "$LEGACY_DIR/legacy2.tsv"
run "$NO_JQ" verify-before-stop "$(printf '%s' "$STOP" | "$REAL_JQ" -c '.session_id = "legacy2"')"
[ "$OUT" = '{"decision": "approve"}' ] && ok || fail "verify-before-stop with node and no jq, a .jsonl session: approves (got $RC: $OUT)"
rm -f "$LEGACY_DIR/legacy2.jsonl" "$LEGACY_DIR/legacy2.tsv"

# Without jq, a lib that lacks a file the node path needs: the Stop hook
# blocks with "myspec lib missing" naming it; mark-code-changed and
# housekeep-nudge say so on stderr. With a node older than 18 the Stop hook
# approves.
for gone in json-read.mjs myspec-config.mjs tool-check.sh; do
  PART="$ROOT/part-stop-${gone%%.*}"
  mkdir -p "$PART"
  cp -R "$PLUGIN/hooks" "$PLUGIN/lib" "$PART/"
  rm -f "$PART/lib/$gone"
  OUT=$(cd "$REPO" && printf '%s' "$STOP" | PATH="$NO_JQ" CLAUDE_PLUGIN_ROOT="$PART" bash "$PART/hooks/verify-before-stop.sh" 2>/dev/null)
  # shellcheck disable=SC2016 # a jq program
  printf '%s' "$OUT" | "$REAL_JQ" -e --arg g "$gone" '.decision == "block" and (.reason | startswith("myspec lib missing") and contains($g))' >/dev/null 2>&1 \
    && ok || fail "verify-before-stop with node, no jq and no lib/$gone: blocks naming it (got: $OUT)"
  OUT=$(cd "$REPO" && printf '%s' "$STOP" | PATH="$ROOT/oldnode:$NO_JQ" CLAUDE_PLUGIN_ROOT="$PART" bash "$PART/hooks/verify-before-stop.sh" 2>/dev/null)
  [ "$OUT" = '{"decision": "approve"}' ] && ok || fail "verify-before-stop with node 16, no jq and no lib/$gone: approves (got: $OUT)"
  [ "$gone" != myspec-config.mjs ] || continue
  for hp in "mark-code-changed:$POSTWRITE" "housekeep-nudge:{\"session_id\":\"s2\",\"cwd\":\"$REPO\",\"hook_event_name\":\"SessionStart\",\"source\":\"startup\"}"; do
    ERR=$(cd "$REPO" && printf '%s' "${hp#*:}" | PATH="$NO_JQ" CLAUDE_PLUGIN_ROOT="$PART" bash "$PART/hooks/${hp%%:*}.sh" 2>&1 >/dev/null)
    [[ "$ERR" == "myspec lib missing: $gone"* ]] && ok || fail "${hp%%:*} with node, no jq and no lib/$gone: says so on stderr (got: $ERR)"
  done
done

printf '\n%d passed, %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
