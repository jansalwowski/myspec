#!/usr/bin/env bash
# Fast tests for start-server.sh shell-only platform decisions.
# Ported from obra/superpowers tests/brainstorm-server (bb92a777); session dirs
# live under .myspec/brainstorm/.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
SERVER_DIR="${BRAINSTORM_TEST_SERVER_DIR:-$SCRIPT_DIR/../../brainstorm-server}"
START_SCRIPT="$SERVER_DIR/start-server.sh"

TEST_DIR="$(mktemp -d "${TMPDIR:-/tmp}/brainstorm-start-test.XXXXXX")"
passed=0
failed=0

cleanup() {
  rm -rf "$TEST_DIR"
}
trap cleanup EXIT

pass() {
  echo "  PASS: $1"
  passed=$((passed + 1))
}

fail() {
  echo "  FAIL: $1"
  echo "    $2"
  failed=$((failed + 1))
}

make_fake_uname() {
  local fake_bin="$1"
  cat > "$fake_bin/uname" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == "-s" ]]; then
  echo "MINGW64_NT-10.0"
else
  /usr/bin/uname "$@"
fi
EOF
  chmod +x "$fake_bin/uname"
}

echo ""
echo "--- start-server.sh platform detection ---"

mkdir -p "$TEST_DIR/fake-bin" "$TEST_DIR/project"
make_fake_uname "$TEST_DIR/fake-bin"

cat > "$TEST_DIR/fake-bin/node" <<'EOF'
#!/usr/bin/env bash
echo "CAPTURED_OWNER_PID=${BRAINSTORM_OWNER_PID:-__UNSET__}"
printf 'CAPTURED_ARGV=%s\n' "$@"
exit 0
EOF
chmod +x "$TEST_DIR/fake-bin/node"

captured=$(
  PATH="$TEST_DIR/fake-bin:$PATH" \
    MSYSTEM="" \
    bash "$START_SCRIPT" --project-dir "$TEST_DIR/project" --foreground 2>/dev/null || true
)
owner_pid_value=$(echo "$captured" | grep "CAPTURED_OWNER_PID=" | head -1 | sed 's/CAPTURED_OWNER_PID=//')

if [[ "$owner_pid_value" == "" || "$owner_pid_value" == "__UNSET__" ]]; then
  pass "clears BRAINSTORM_OWNER_PID when uname reports a Windows-like shell"
else
  fail "clears BRAINSTORM_OWNER_PID when uname reports a Windows-like shell" \
       "expected empty or unset, got '$owner_pid_value'"
fi

if grep -Eq '^CAPTURED_ARGV=--brainstorm-server-id=[A-Za-z0-9_-]{32,64}$' <<< "$captured"; then
  pass "passes shell-safe server instance id argv"
else
  fail "passes shell-safe server instance id argv" \
       "expected exact --brainstorm-server-id=<safe id> argv line, got: $captured"
fi

server_id_file=$(find "$TEST_DIR/project/.myspec/brainstorm" -name server-instance-id -print 2>/dev/null | head -1)
server_id_value=""
if [[ -n "$server_id_file" ]]; then
  server_id_value="$(tr -d '\r\n' < "$server_id_file")"
fi
if [[ "$server_id_value" =~ ^[A-Za-z0-9_-]{32,64}$ ]]; then
  pass "writes shell-safe server-instance-id state file"
else
  fail "writes shell-safe server-instance-id state file" \
       "expected valid id in state, got '$server_id_value'"
fi

ignore_file="$TEST_DIR/project/.myspec/brainstorm/.gitignore"
if [[ "$(cat "$ignore_file" 2>/dev/null)" == "*" ]]; then
  pass "--project-dir writes a self-ignoring .myspec/brainstorm/.gitignore"
else
  fail "--project-dir writes a self-ignoring .myspec/brainstorm/.gitignore" \
       "expected '*', got '$(cat "$ignore_file" 2>&1)'"
fi

printf 'mine\n' > "$ignore_file"
PATH="$TEST_DIR/fake-bin:$PATH" MSYSTEM="" \
  bash "$START_SCRIPT" --project-dir "$TEST_DIR/project" --foreground >/dev/null 2>&1 || true
if [[ "$(cat "$ignore_file")" == "mine" ]]; then
  pass "an existing .myspec/brainstorm/.gitignore is left alone"
else
  fail "an existing .myspec/brainstorm/.gitignore is left alone" "got '$(cat "$ignore_file")'"
fi

rm -rf "$TEST_DIR/project"/*

cat > "$TEST_DIR/fake-bin/node" <<'EOF'
#!/usr/bin/env bash
echo "FOREGROUND_MODE=true"
exit 0
EOF
chmod +x "$TEST_DIR/fake-bin/node"

captured=$(
  PATH="$TEST_DIR/fake-bin:$PATH" \
    MSYSTEM="" \
    bash "$START_SCRIPT" --project-dir "$TEST_DIR/project" 2>/dev/null || true
)

if grep -q "FOREGROUND_MODE=true" <<< "$captured"; then
  pass "auto-foregrounds when uname reports a Windows-like shell"
else
  fail "auto-foregrounds when uname reports a Windows-like shell" \
       "expected foreground node path, got: $captured"
fi

echo ""
echo "--- start-server.sh arguments ---"

help_out=$(bash "$START_SCRIPT" --help 2>&1); help_rc=$?
missing=""
for flag in --project-dir --host --url-host --idle-timeout-minutes --open --foreground --background --help; do
  [[ "$help_out" == *"$flag"* ]] || missing="$missing $flag"
done
if [[ $help_rc -eq 0 && -z "$missing" ]]; then
  pass "--help exits 0 and lists every flag"
else
  fail "--help exits 0 and lists every flag" "rc=$help_rc missing:$missing"
fi

bad_out=$(bash "$START_SCRIPT" --bogus 2>&1); bad_rc=$?
if [[ $bad_rc -eq 1 && "$bad_out" == *"Unknown argument: --bogus"* && "$bad_out" == *"--idle-timeout-minutes"* && "$bad_out" == *"--help"* ]]; then
  pass "an unknown argument fails and lists the valid flags"
else
  fail "an unknown argument fails and lists the valid flags" "rc=$bad_rc out=$bad_out"
fi

echo ""
echo "--- start-server.sh startup timeout ---"

# make_fast_sleep <bin dir> <file>: a sleep there that counts each 0.1 s step in
# <bin dir>/waits and does not spend the first 50, the start's wait. The steps
# after them are slept: they are stop_server_process's time between TERM and
# KILL. It holds the first step until <file> exists, so a slow machine cannot
# end the wait before the fake node runs. Any other duration is slept.
make_fast_sleep() {
  cat > "$1/sleep" <<EOF
#!/usr/bin/env bash
[ "\$1" = 0.1 ] || exec /bin/sleep "\$@"
echo >> "$1/waits"
[ "\$(grep -c '' "$1/waits")" -le 50 ] || exec /bin/sleep 0.1
for _ in {1..200}; do [ -e "$2" ] && exit 0; /bin/sleep 0.1; done
EOF
  chmod +x "$1/sleep"
}

# A node that dies at once: the start times out and must point at the log.
# Only node is faked (uname stays real), so the start runs in the background.
mkdir -p "$TEST_DIR/node-only-bin"
cat > "$TEST_DIR/node-only-bin/node" <<'EOF'
#!/usr/bin/env bash
echo 'Error: listen EACCES "bad" \ host'
printf 'not utf-8 \377 kept after\n'
: > "${BASH_SOURCE[0]%/*}/ran"
exit 1
EOF
chmod +x "$TEST_DIR/node-only-bin/node"
make_fast_sleep "$TEST_DIR/node-only-bin" "$TEST_DIR/node-only-bin/ran"

timeout_out=$(PATH="$TEST_DIR/node-only-bin:$PATH" bash "$START_SCRIPT" --project-dir "$TEST_DIR/project" 2>&1); timeout_rc=$?
# fatal: JSON must be valid UTF-8, not only parse after replacement.
parsed=$(printf '%s' "$timeout_out" | node -e '
  const c = []; process.stdin.on("data", d => { c.push(d); }).on("end", () => {
    const s = new TextDecoder("utf-8", { fatal: true }).decode(Buffer.concat(c));
    const j = JSON.parse(s); console.log(j.log + "|" + j.log_tail);
  });' 2>&1)
if [[ $timeout_rc -eq 1 && "$parsed" == *'/state/server.log|Error: listen EACCES "bad" \ host'* \
      && "$parsed" == *'kept after'* ]]; then
  pass "startup timeout error is valid JSON naming the log and its last lines"
else
  fail "startup timeout error is valid JSON naming the log and its last lines" \
       "rc=$timeout_rc out=$timeout_out parsed=$parsed"
fi
waits=$(grep -c '' "$TEST_DIR/node-only-bin/waits")
if [[ "$waits" -eq 50 ]]; then
  pass "startup timeout comes after 50 waits of 0.1 s"
else
  fail "startup timeout comes after 50 waits of 0.1 s" "waited $waits times"
fi

# A start slower than the 5 s wait: the timeout must stop the server it
# started and leave the state as stop-server.sh does, so a failed start leaves
# nothing running and no session that looks alive. The fake node writes
# server-info at once (as if it came up just after the last check) but never
# logs server-started. It traps TERM, takes 0.7 s to stop, and kills its sleep
# child, so nothing it started outlives it.
mkdir -p "$TEST_DIR/slow-bin" "$TEST_DIR/slow-state" "$TEST_DIR/slow-project"
cat > "$TEST_DIR/slow-bin/node" <<EOF
#!/usr/bin/env bash
echo \$\$ > "$TEST_DIR/slow-state/pid"
echo '{"type":"server-info"}' > "\$BRAINSTORM_DIR/state/server-info"
sleep 30 &
child=\$!
trap '/bin/sleep 0.7; kill "\$child" 2>/dev/null; : > "$TEST_DIR/slow-state/stopped"; exit 0' TERM
echo "\$child" > "$TEST_DIR/slow-state/child"
wait "\$child"
EOF
chmod +x "$TEST_DIR/slow-bin/node"
make_fast_sleep "$TEST_DIR/slow-bin" "$TEST_DIR/slow-state/child"

slow_out=$(PATH="$TEST_DIR/slow-bin:$PATH" bash "$START_SCRIPT" --project-dir "$TEST_DIR/slow-project" 2>&1); slow_rc=$?
slow_pid="$(cat "$TEST_DIR/slow-state/pid" 2>/dev/null)"
slow_child="$(cat "$TEST_DIR/slow-state/child" 2>/dev/null)"
slow_state="$(find "$TEST_DIR/slow-project/.myspec/brainstorm" -type d -name state -print 2>/dev/null | head -1)"
slow_alive="no"
for p in $slow_pid $slow_child; do
  kill -0 "$p" 2>/dev/null && slow_alive="yes"
done
if [[ $slow_rc -eq 1 && "$slow_out" == *"failed to start within 5 seconds"* && -n "$slow_pid" \
      && -n "$slow_child" && "$slow_alive" == "no" && -n "$slow_state" && ! -e "$slow_state/server.pid" ]]; then
  pass "startup timeout stops the server and removes its PID file"
else
  fail "startup timeout stops the server and removes its PID file" \
       "rc=$slow_rc pid=$slow_pid child=$slow_child alive=$slow_alive state=$slow_state out=$slow_out"
fi

if [[ -e "$TEST_DIR/slow-state/stopped" ]]; then
  pass "startup timeout gives the server time to stop before KILL"
else
  fail "startup timeout gives the server time to stop before KILL" "killed before its TERM trap ended"
fi

# Skills read "server-info present, no server-stopped" as a live session.
if [[ -n "$slow_state" && ! -e "$slow_state/server-info" ]] \
    && grep -q '"reason":"start_timeout"' "$slow_state/server-stopped" 2>/dev/null; then
  pass "startup timeout removes server-info and writes server-stopped"
else
  fail "startup timeout removes server-info and writes server-stopped" \
       "server-info=$([[ -e "$slow_state/server-info" ]] && echo present || echo absent) server-stopped=$(cat "$slow_state/server-stopped" 2>&1)"
fi
for p in $slow_pid $slow_child; do
  if kill -0 "$p" 2>/dev/null; then kill -9 "$p" 2>/dev/null; fi
done

echo ""
echo "--- Results: $passed passed, $failed failed ---"
if [[ $failed -gt 0 ]]; then
  exit 1
fi
