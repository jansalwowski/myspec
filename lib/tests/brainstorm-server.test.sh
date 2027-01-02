#!/usr/bin/env bash
# Runs the brainstorm-server suites in lib/tests/brainstorm-server/: every
# *.test.js with node and every *.test.sh with bash, side by side: they mostly
# wait for a server or a timer, and each has its own port and directory.
# watch-report.test.js runs alone, after them: it takes a file whose creation
# and write are some milliseconds apart as written twice. The
# output is printed in order at the end. Ported from
# obra/superpowers tests/brainstorm-server; no npm dependencies, so the
# WebSocket client is lib/tests/brainstorm-server/ws-client.cjs.
#
# Usage: brainstorm-server.test.sh
# Env:   BRAINSTORM_TEST_SERVER_DIR  run against another copy of
#        lib/brainstorm-server (default: the shipped one)
# Exit:  0 when every suite passed, 1 otherwise.

set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/brainstorm-server"
if ! command -v node >/dev/null 2>&1; then
  echo "FATAL: node not found" >&2
  exit 1
fi

LOGS=$(mktemp -d) || exit 1
trap 'rm -rf "$LOGS"' EXIT

failed=()
ran=0
names=()
for suite in "$DIR"/*.test.js "$DIR"/*.test.sh; do
  [ -f "$suite" ] || continue
  name="${suite#"$DIR"/}"
  names+=("$name")
  [ "$name" != watch-report.test.js ] || continue
  case "$suite" in *.js) run=node ;; *) run=bash ;; esac
  { "$run" "$suite" > "$LOGS/$name.log" 2>&1; echo "$?" > "$LOGS/$name.rc"; } &
done
wait
name=watch-report.test.js
node "$DIR/$name" > "$LOGS/$name.log" 2>&1; echo "$?" > "$LOGS/$name.rc"
for name in ${names[@]+"${names[@]}"}; do
  echo "=== $name"
  cat "$LOGS/$name.log"
  rc=$(cat "$LOGS/$name.rc" 2>/dev/null || echo none)
  ran=$((ran + 1))
  [ "$rc" = 0 ] || failed+=("$name (exit $rc)")
done

echo ""
if [ "$ran" -eq 0 ]; then
  echo "brainstorm-server: no suites found in $DIR" >&2
  exit 1
fi
if [ ${#failed[@]} -gt 0 ]; then
  printf 'brainstorm-server: FAILED %s\n' "${failed[@]}" >&2
  echo "brainstorm-server: $((ran - ${#failed[@]}))/$ran suites passed"
  exit 1
fi
echo "brainstorm-server: $ran/$ran suites passed"
