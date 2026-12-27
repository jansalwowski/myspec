#!/usr/bin/env bash
# Fixture for visualize-options' Submit wait (skills/visualize-options/SKILL.md,
# step 3), run as the skill prints it.
#
# Issue #411: on a normal Submit, server-stopped does not exist, so the
# trailing `cat` failed and the command exited 1 after printing the answer.
# Run in the background, the task then reported "failed". Now every way the
# wait ends (Submit, server stopped, session dir gone) exits 0.
#
# Usage: visualize-options-wait.test.sh [path-to-plugin-root]

set -uo pipefail

PLUGIN="${1:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)}"
SKILL="$PLUGIN/skills/visualize-options/SKILL.md"
[ -f "$SKILL" ] || { echo "FATAL: $SKILL not found" >&2; exit 1; }

ROOT=$(cd "$(mktemp -d)" && pwd -P)
trap 'rm -rf "$ROOT"' EXIT

PASS=0
FAIL=0
ok()   { PASS=$((PASS + 1)); }
fail() { FAIL=$((FAIL + 1)); printf 'FAIL  %s\n' "$1" >&2; }

# The wait line, with its placeholders filled for screen s1 and $ROOT/state.
WAIT=$(grep -m1 '^until grep' "$SKILL")
[ -n "$WAIT" ] || { echo "FATAL: no wait loop in $SKILL" >&2; exit 1; }
WAIT=${WAIT//\{id\}/s1}
WAIT=${WAIT//<state_dir>/$ROOT/state}
WAIT=${WAIT//<plugin lib>/$PLUGIN/lib}

wait_() {  # wait_ -> sets OUT and RC; the state is prepared before the call
  OUT=$(bash -c "$WAIT" 2>&1)
  RC=$?
}

# Submit: answer.json names this screen, no server-stopped.
rm -rf "$ROOT/state"; mkdir -p "$ROOT/state"
echo '{"screen": "s1.html", "answers": {}}' > "$ROOT/state/answer.json"
wait_
[ "$RC" = 0 ] && ok || fail "Submit: the wait exits 0 (got $RC)"
case "$OUT" in *'"screen": "s1.html"'*) ok ;; *) fail "Submit: the wait prints answer.json" ;; esac

# Server stopped while an earlier screen's answer is still on disk.
rm -rf "$ROOT/state"; mkdir -p "$ROOT/state"
echo '{"screen": "s0.html", "answers": {}}' > "$ROOT/state/answer.json"
echo 'stopped: idle' > "$ROOT/state/server-stopped"
wait_
[ "$RC" = 0 ] && ok || fail "server stopped: the wait exits 0 (got $RC)"
case "$OUT" in *'stopped: idle'*) ok ;; *) fail "server stopped: the wait prints server-stopped" ;; esac

# Session dir gone (a temp session deleted, a killed server).
rm -rf "$ROOT/state"
wait_
[ "$RC" = 0 ] && ok || fail "dir gone: the wait exits 0 (got $RC)"
case "$OUT" in *deadline:*) fail "dir gone: the wait does not report the deadline" ;; *) ok ;; esac

# At the deadline. SECONDS starts past any deadline; the alarm keeps a loop
# without one from hanging this test.
deadline_() {  # deadline_ -> sets OUT and RC
  OUT=$(perl -e 'alarm 5; exec @ARGV' bash -c "SECONDS=1000000; $WAIT" 2>&1)
  RC=$?
}
expect_deadline() {  # expect_deadline <case> <running|gone>
  [ "$RC" = 0 ] && ok || fail "$1: the wait ends by itself and exits 0 (got $RC)"
  [ "$OUT" = "deadline: server $2" ] && ok || fail "$1: the wait reports the server $2 (got: $OUT)"
}

# Server killed from outside: no answer, no server-stopped, and the session dir
# stays, with or without its server.pid.
rm -rf "$ROOT/state"; mkdir -p "$ROOT/state"
deadline_
expect_deadline "deadline, no server.pid" gone
sleep 0 & DEAD=$!
wait "$DEAD"
echo "$DEAD" > "$ROOT/state/server.pid"
deadline_
expect_deadline "deadline, dead server" gone

# Server still up: a page load restarts its idle timeout, so it can outlive the
# wait and accept a Submit later. The skill then starts the wait again.
SERVER_ID=0123456789abcdef0123456789abcdef
echo "$SERVER_ID" > "$ROOT/state/server-instance-id"
perl -e 'sleep 30' -- "--brainstorm-server-id=$SERVER_ID" & LIVE=$!
echo "$LIVE" > "$ROOT/state/server.pid"
sleep 0.2  # let the fork exec, so its command line carries the id
deadline_
expect_deadline "deadline, live server" running
kill "$LIVE" 2>/dev/null
wait "$LIVE" 2>/dev/null

# The dead server's pid was taken by another process (here: this test).
echo "$$" > "$ROOT/state/server.pid"
deadline_
expect_deadline "deadline, reused pid" gone

# That Submit arrived between two waits: the next one prints it.
echo '{"screen": "s1.html", "answers": {}}' > "$ROOT/state/answer.json"
wait_
[ "$RC" = 0 ] && [ "$OUT" = '{"screen": "s1.html", "answers": {}}' ] && ok \
  || fail "late Submit: the wait started again prints only the answer (exit $RC, got: $OUT)"

# The deadline must not end a wait on a server that has yet to reach its default
# idle timeout.
IDLE_H=$(sed -nE 's/.*ms > 0 \? ms : ([0-9]+) \* 60 \* 60 \* 1000;.*/\1/p' "$PLUGIN/lib/brainstorm-server/server.cjs")
DEADLINE=$(printf '%s\n' "$WAIT" | sed -nE 's/.*[$]SECONDS -ge ([0-9]+).*/\1/p')
[ -n "$IDLE_H" ] && [ "${DEADLINE:-0}" -gt $((IDLE_H * 3600)) ] && ok \
  || fail "deadline: ${DEADLINE:-none} s is past the server's default idle timeout (${IDLE_H:-not found} h)"

echo "visualize-options-wait: $PASS passed, $FAIL failed"
[ "$FAIL" = 0 ]
