#!/usr/bin/env bash
# Tests for lib/playbook-state.mjs: the run state of /myspec:playbook run
# (start, step through a chain, next along edges and gates, loop limits, a
# changed playbook, list, stop, and the default state directory).
#
# Usage: playbook-state.test.sh [path-to-script]

set -uo pipefail

HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
SCRIPT="${1:-$HERE/../playbook-state.mjs}"
PLUGIN=$(cd "$HERE/../.." && pwd)

if [ ! -f "$SCRIPT" ]; then
  echo "FATAL: script not found: $SCRIPT" >&2
  exit 1
fi

ROOT=$(cd "$(mktemp -d)" && pwd -P)
trap 'rm -rf "$ROOT"' EXIT
STATE="$ROOT/state"

PASS=0
FAIL=0
ok()   { PASS=$((PASS + 1)); }
fail() { FAIL=$((FAIL + 1)); printf 'FAIL  %s\n' "$1" >&2; }

expect_status() {   # expect_status <code> <description>
  if [ "$STATUS" = "$1" ]; then ok; else fail "$2 (exit $STATUS, want $1; output: $OUTPUT)"; fi
}
expect_line() {     # expect_line <regex> <description>
  if grep -Eq -- "$1" <<<"$OUTPUT"; then ok; else fail "$2 (no line matching: $1; output: $OUTPUT)"; fi
}

st() { OUTPUT=$(node "$SCRIPT" "$@" --state-dir "$STATE" 2>&1); STATUS=$?; }
field() { node -e 'const o=JSON.parse(process.argv[1]); console.log(process.argv[2].split(".").reduce((v,k)=>v?.[k],o))' "$OUTPUT" "$1"; }

cp "$PLUGIN/playbooks/autonomous-build.md" "$ROOT/autonomous-build.md"
PB="$ROOT/autonomous-build.md"

# --- start ---
st start "$PB"
expect_status 1 "start without --feature on a {feature} playbook: refused"
expect_line 'add --feature' "start without --feature: says how"
st start "$PB" --feature Bad_Name
expect_status 1 "bad feature name: refused"
st start "$PB" --feature demo
expect_status 0 "start: exit 0"
[ "$(field run)" = autonomous-build-demo-1 ] && ok || fail "start: run id (output: $OUTPUT)"
[ "$(field node.id)" = build ] && ok || fail "start: first node is start"
[ "$(field node.skill)" = myspec:feature-spec ] && ok || fail "start: chain begins at its first skill"
[ "$(field node.args)" = demo ] && ok || fail "start: {feature} replaced in args"
[ "$(field node.autopilot)" = true ] && ok || fail "start: node autopilot shown"
[ -f "$STATE/autonomous-build-demo-1.json" ] && ok || fail "start: state file written"
st start "$PB" --feature demo
[ "$(field run)" = autonomous-build-demo-2 ] && ok || fail "second start: next free id"
RUN=autonomous-build-demo-1

# --- chain steps ---
st step $RUN --result "spec written"
expect_status 0 "step: exit 0"
[ "$(field node.skill)" = myspec:feature-spec-review ] && ok || fail "step: next skill of the chain"
for _ in 1 2 3 4 5; do st step $RUN --result ok; done
[ "$(field node.skill)" = myspec:feature-implement-review ] && ok || fail "steps: at the last skill"
st step $RUN --result ok
expect_status 1 "step past the last skill: refused"
expect_line 'use next' "step past the last skill: says next"

# --- next: single edge, gate, unknown when ---
st next $RUN --result "implementation reviewed"
[ "$(field node.id)" = present ] && ok || fail "next: single edge taken (output: $OUTPUT)"
st step $RUN --result x
expect_status 1 "step on a prompt node: refused"
st next $RUN --result shown
[ "$(field node.kind)" = gate ] && ok || fail "next: reaches the gate"
st next $RUN --result asked
expect_status 1 "next on a gate without --when: refused"
expect_line 'accept \| fix \| stop' "next on a gate: lists the options"
st next $RUN --result asked --when maybe
expect_status 1 "next with an unknown when: refused"
st next $RUN --result "person wants fixes" --when FIX
expect_status 0 "next: when matches without case"
[ "$(field node.id)" = fixes ] && ok || fail "next: gate answer picks the edge"

# --- loop limit ---
for _ in 1 2; do
  st next $RUN --result fixed; st next $RUN --result shown; st next $RUN --result again --when fix
done
st next $RUN --result fixed
expect_status 0 "third loop: allowed"
st next $RUN --result shown; st next $RUN --result again --when fix
st next $RUN --result fixed
expect_status 4 "fourth loop: max reached, exit 4"
expect_line 'taken 3 time' "max reached: says how often"
st next $RUN --result fixed --over-max
expect_status 0 "over-max: allowed"

# --- show, list ---
st show $RUN
expect_status 0 "show: exit 0"
node -e 'const o=JSON.parse(process.argv[1]); if (o.history.length < 10 || o.loops["fixes>present"] !== 4) process.exit(1)' "$OUTPUT" && ok || fail "show: history and loop count (output: $OUTPUT)"
st list
expect_line "^$RUN	active	autonomous-build	demo	present	" "list: the open run"

# --- a changed playbook ---
printf '\nChanged.\n' >> "$PB"
st next $RUN --result shown
expect_status 5 "changed playbook: next refused"
st show $RUN
expect_status 5 "changed playbook: show refused"
st show $RUN --accept-change
expect_status 0 "accept-change: exit 0"
st next $RUN --result shown
expect_status 0 "after accept-change: next works"
grep -q '"playbook-changed"' "$STATE/$RUN.json" && ok || fail "accept-change: recorded in history"

# --- end, stop ---
st next $RUN --result ok --when accept
st next $RUN --result "no findings"
st next $RUN --result merged
expect_status 0 "to the end: exit 0"
[ "$(field status)" = "done" ] && ok || fail "end node: run done (output: $OUTPUT)"
st next $RUN --result again
expect_status 1 "next on a done run: refused"
st stop autonomous-build-demo-2 --reason "not needed"
expect_line 'stopped at build' "stop: says where"
st list
expect_line '^no open playbook runs$' "list: done and stopped runs are hidden"
st show ../etc
expect_status 1 "show: run id with a path refused"

# --- a playbook with findings is not started ---
printf -- '---\nname: broken\ndescription: x\nstart: a\nnodes:\n  - { id: a, prompt: x }\nedges: []\n---\n' > "$ROOT/broken.md"
st start "$ROOT/broken.md"
expect_status 2 "playbook with findings: exit 2"

# --- default state dir: the main checkout, ignored by git ---
REPO="$ROOT/repo"
git init -q "$REPO" && git -C "$REPO" -c user.email=t@t -c user.name=t commit -q --allow-empty -m init
cp "$PLUGIN/playbooks/new-feature.md" "$ROOT/new-feature.md"
OUTPUT=$(cd "$REPO" && node "$SCRIPT" start "$ROOT/new-feature.md" --feature x 2>&1); STATUS=$?
expect_status 0 "default state dir: start works"
[ -f "$REPO/.claude/state/playbooks/new-feature-x-1.json" ] && ok || fail "default state dir: under the main checkout"
git -C "$REPO" check-ignore -q "$REPO/.claude/state/playbooks/new-feature-x-1.json" && ok || fail "default state dir: ignored by git"

printf '%d passed, %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
