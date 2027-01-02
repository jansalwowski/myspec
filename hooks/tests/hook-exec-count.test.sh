#!/usr/bin/env bash
# How many commands each hook call starts. A user waits for every process a
# hook launches (25 to 50 ms each on a Mac), on every tool call, so a new one
# must be a decision, not an accident. A PATH shim logs each external command
# a hook runs; the counts below are exact for this fixture. They leave out
# the launch of the hook itself, subshell forks, and `bash`, which a hook
# runs only as `bash <lib script>`. How hooks.json launches a hook is checked
# in lib/tests/manifest-regression.test.sh.
#
# A count went up: use a helper (dirname_to, basename_to, scan_both_to, the
# checkout_facts cache, one more payload_parse field) or, when the process is
# needed, raise the number here and say why in the pull request. A count went
# down: lower it.
#
# Usage: hook-exec-count.test.sh [plugin-root]

set -uo pipefail

PLUGIN="${1:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)}"
export CLAUDE_PLUGIN_ROOT="$PLUGIN"
unset MYSPEC_ISOLATION CLAUDE_PROJECT_DIR

PASS=0
FAIL=0
ok()   { PASS=$((PASS + 1)); }
fail() { FAIL=$((FAIL + 1)); printf 'FAIL  %s\n' "$1" >&2; }

command -v jq >/dev/null 2>&1 || { echo "SKIP  jq not found" >&2; exit 0; }

ROOT=$(cd "$(mktemp -d)" && pwd -P)
trap 'rm -rf "$ROOT"' EXIT
SHIM="$ROOT/shim" LOG="$ROOT/log" REPO="$ROOT/repo"
mkdir -p "$SHIM" "$REPO/src"

# Every command on PATH that a hook or lib script could start, found on the
# real PATH. gh is a stub: guard-public-posts.sh only asks whether it exists.
for c in awk basename cat cksum cmp comm cp cut date dirname env expr find git grep head jq ln ls mkdir mktemp mv node \
    openssl paste perl ps readlink rm sed sha256sum shasum sleep sort stat tail tee touch tr uname uniq wc xargs; do
  real=$(type -P "$c") || continue
  printf '#!/bin/sh\necho %s >> "%s"\nexec "%s" "$@"\n' "$c" "$LOG" "$real" > "$SHIM/$c"
  chmod +x "$SHIM/$c"
done
printf '#!/bin/sh\n' > "$SHIM/gh"; chmod +x "$SHIM/gh"

git init -q -b feat/x "$REPO"
printf '{"aiDir":".ai"}\n' > "$REPO/.myspec.json"
printf '.claude/state/\n' > "$REPO/.gitignore"
printf 'export const a = 1\n' > "$REPO/src/a.ts"
git -C "$REPO" add -A
git -C "$REPO" -c user.name=t -c user.email=t@t commit -qm init

# count <want> <desc> <hook> <payload>: the commands one call of the hook runs.
count() {
  local n rc=0 out
  : > "$LOG"
  out=$(cd "$REPO" && printf '%s' "$4" | PATH="$SHIM:$PATH" bash "$PLUGIN/hooks/$3" 2>&1) || rc=$?
  n=$(wc -l < "$LOG" | tr -d ' ')
  # A hook that failed early starts few processes; that is no saving.
  case "$out" in ''|'{"decision": "approve"}') ;; *) rc="$rc, output: ${out:0:200}" ;; esac
  if [ "$n" = "$1" ] && [ "$rc" = 0 ]; then ok; else
    fail "$2: $3 runs $1 commands (got $n: $(sort "$LOG" | uniq -c | tr -s ' \n' ' '); rc $rc)"
  fi
}
bash_call() {  # bash_call <event> <command>
  jq -nc --arg e "$1" --arg c "$2" --arg d "$REPO" \
    '{hook_event_name: $e, session_id: "execs", cwd: $d, tool_name: "Bash", tool_use_id: "t1", tool_input: {command: $c}}'
}
edit_call() {  # edit_call <event>
  jq -nc --arg e "$1" --arg d "$REPO" \
    '{hook_event_name: $e, session_id: "execs", cwd: $d, tool_name: "Edit", tool_input: {file_path: ($d + "/src/a.ts"), old_string: "a", new_string: "b"}}'
}

LIST='git status && ls src | head -5'
count 3 "Pre Bash, a list"  guard-worktree-context.sh "$(bash_call PreToolUse "$LIST")"
count 0 "Pre Bash, a list"  guard-public-posts.sh     "$(bash_call PreToolUse "$LIST")"
count 3 "Pre Bash, a list"  mark-code-changed.sh      "$(bash_call PreToolUse "$LIST")"
count 3 "Post Bash, a list" mark-code-changed.sh      "$(bash_call PostToolUse "$LIST")"
count 2 "Pre Bash, a plain command"  guard-worktree-context.sh "$(bash_call PreToolUse 'ls src')"
count 2 "Pre Bash, a plain command"  mark-code-changed.sh      "$(bash_call PreToolUse 'ls src')"
count 2 "Post Bash, a plain command" mark-code-changed.sh      "$(bash_call PostToolUse 'ls src')"
# The slow check watch: nothing for a fast command, whatever it is, and one
# cat for a payload past 4096 characters. A slow command that is no check
# stops before the settings and the ledger.
timed() { bash_call PostToolUse "$1" | jq -c --argjson ms "$2" '. + {duration_ms: $ms}'; }
count 0 "Post Bash, a fast check" watch-slow-checks.sh "$(timed 'make test' 29999)"
count 1 "Post Bash, a fast command, a long payload" watch-slow-checks.sh "$(timed "ls # $(printf '%05000d' 0)" 900)"
count 3 "Post Bash, a slow command, no check" watch-slow-checks.sh "$(timed 'make build' 400000)"
# A payload past 4096 characters: one cat more, whatever its size.
count 4 "Pre Bash, a long command" guard-worktree-context.sh "$(bash_call PreToolUse "$LIST # $(printf '%05000d' 0)")"
count 6 "Stop, nothing written" verify-before-stop.sh \
  "$(jq -nc --arg d "$REPO" '{hook_event_name: "Stop", session_id: "execs", cwd: $d, stop_hook_active: false}')"
# The first edit creates the session log; the next one is the usual case.
(cd "$REPO" && edit_call PostToolUse | bash "$PLUGIN/hooks/mark-code-changed.sh") >/dev/null 2>&1
count 3 "Post Edit, a source file" mark-code-changed.sh "$(edit_call PostToolUse)"
# shellcheck disable=SC2016 # literal backticks: the log's markdown
[ "$(grep -cF -- '- `src/a.ts`' "$REPO/.claude/state/sessions/execs.md")" = 1 ] && ok || fail "the log names the edited file once"

printf '\n%d passed, %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
