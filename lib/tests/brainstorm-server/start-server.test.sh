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

if echo "$captured" | grep -Eq '^CAPTURED_ARGV=--brainstorm-server-id=[A-Za-z0-9_-]{32,64}$'; then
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

if echo "$captured" | grep -q "FOREGROUND_MODE=true"; then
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

# A node that dies at once: the start times out and must point at the log.
# Only node is faked (uname stays real), so the start runs in the background.
mkdir -p "$TEST_DIR/node-only-bin"
cat > "$TEST_DIR/node-only-bin/node" <<'EOF'
#!/usr/bin/env bash
echo 'Error: listen EACCES "bad" \ host'
printf 'not utf-8 \377 kept after\n'
exit 1
EOF
chmod +x "$TEST_DIR/node-only-bin/node"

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

# A start slower than the 5 s wait: the timeout must stop the server it
# started and remove the PID file, so a failed start leaves nothing running.
# The fake node is still in its startup delay when the timeout fires; it must
# never reach the point where it would be serving.
mkdir -p "$TEST_DIR/slow-bin" "$TEST_DIR/slow-state" "$TEST_DIR/slow-project"
cat > "$TEST_DIR/slow-bin/node" <<EOF
#!/usr/bin/env bash
echo \$\$ > "$TEST_DIR/slow-state/pid"
sleep 10
echo late > "$TEST_DIR/slow-state/started"
exec sleep 30
EOF
chmod +x "$TEST_DIR/slow-bin/node"

slow_start=$SECONDS
slow_out=$(PATH="$TEST_DIR/slow-bin:$PATH" bash "$START_SCRIPT" --project-dir "$TEST_DIR/slow-project" 2>&1); slow_rc=$?
slow_pid="$(cat "$TEST_DIR/slow-state/pid" 2>/dev/null)"
slow_pid_file="$(find "$TEST_DIR/slow-project/.myspec/brainstorm" -name server.pid -print 2>/dev/null | head -1)"
slow_alive="no"
[[ -n "$slow_pid" ]] && kill -0 "$slow_pid" 2>/dev/null && slow_alive="yes"
# Past the fake node's 10 s delay: a surviving wrapper would have written "started".
sleep $(( 11 - (SECONDS - slow_start) > 0 ? 11 - (SECONDS - slow_start) : 0 ))
if [[ $slow_rc -eq 1 && "$slow_out" == *"failed to start within 5 seconds"* && -n "$slow_pid" \
      && "$slow_alive" == "no" && -z "$slow_pid_file" && ! -e "$TEST_DIR/slow-state/started" ]]; then
  pass "startup timeout stops the server and removes its PID file"
else
  fail "startup timeout stops the server and removes its PID file" \
       "rc=$slow_rc pid=$slow_pid alive=$slow_alive pid_file=$slow_pid_file started=$([[ -e "$TEST_DIR/slow-state/started" ]] && echo yes || echo no) out=$slow_out"
fi
[[ -n "$slow_pid" ]] && kill -9 "$slow_pid" 2>/dev/null

echo ""
echo "--- Results: $passed passed, $failed failed ---"
if [[ $failed -gt 0 ]]; then
  exit 1
fi
