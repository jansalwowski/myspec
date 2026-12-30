#!/usr/bin/env bash
# Tests for lib/playbook-state.mjs: the run state of /myspec:playbook run
# (start, step through a chain, next along edges and gates, loop limits, a
# changed playbook, list, stop, the default state directory, and two runs in two worktrees).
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
gate() { node "$SCRIPT" ask "$1" --state-dir "$STATE" >/dev/null 2>&1; st next "$@"; }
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
st next $RUN --result "skipping ahead"
expect_status 1 "next in the middle of a chain: refused"
expect_line 'skill 1 of 7' "next mid-chain: says where the chain is"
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
st next $RUN --result "then go on" --when accept
expect_status 1 "next on a gate that was not asked: refused (rc.1 dogfood test L, bug 1)"
expect_line 'was not asked: run ask' "unasked gate: says to run ask"
st ask $RUN
expect_status 0 "ask on a gate: exit 0"
st show $RUN
st next $RUN --result "then go on" --when accept
expect_status 1 "after show (a resume), the gate must be asked again (review of #846)"
st ask $RUN
st next $RUN --result asked
expect_status 1 "next on a gate without --when: refused"
expect_line 'accept \| fix \| stop' "next on a gate: lists the options"
st next $RUN --result asked --when maybe
expect_status 1 "next with an unknown when: refused"
st next $RUN --result "person wants fixes" --when FIX
expect_status 0 "next: when matches without case"
[ "$(field node.id)" = fixes ] && ok || fail "next: gate answer picks the edge"

st next $RUN --result fixed; st next $RUN --result shown
st next $RUN --result again --when fix
expect_status 1 "a gate visited again must be asked again"
st ask $RUN; st next $RUN --result again --when fix
OUTPUT=$(node "$SCRIPT" ask $RUN --state-dir "$STATE" 2>&1); STATUS=$?
expect_status 1 "ask on a node that is not a gate: refused"

# --- loop limit ---
st next $RUN --result fixed; st next $RUN --result shown; gate $RUN --result again --when fix
st next $RUN --result fixed
expect_status 0 "third loop: allowed"
st next $RUN --result shown; gate $RUN --result again --when fix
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
st report $RUN
expect_line '^- The playbook file changed during the run; the change was accepted at ' "report: an accepted playbook change is listed"
expect_line '^\| 1 \| build: myspec:feature-spec \| .* \| next step \|$' "report: a chain step says the chain goes on"

# --- a skill node's history names its skill (extract reads it) ---
cat > "$ROOT/one.md" <<'PB'
---
name: one
description: One skill
start: r
nodes:
  - { id: r, skill: code-review }
  - { id: z, end: "Done" }
---
PB
st start "$ROOT/one.md"
ORUN=$(field run)
st next "$ORUN" --result reviewed
node -e 'const r=require(process.argv[1]); if (r.history[0].skill !== "code-review") process.exit(1)' "$STATE/$ORUN.json" && ok || fail "next: a skill node's history entry names its skill"
cat > "$ROOT/loopy.md" <<'PB'
---
name: loopy
description: A skill node in a loop that stops at its max
start: r
nodes:
  - { id: r, skill: code-review }
  - { id: z, end: "Done" }
edges:
  - { from: r, to: r, when: "findings", max: 1, on_max: stop }
  - { from: r, to: z, when: else }
---
PB
st start "$ROOT/loopy.md"
LPRUN=$(field run)
st next "$LPRUN" --result one --when findings
st next "$LPRUN" --result two --when findings
node -e 'const r=require(process.argv[1]); const h=r.history.at(-1); if (r.status !== "stopped" || h.event !== "max-reached" || h.skill !== "code-review") process.exit(1)' "$STATE/$LPRUN.json" && ok || fail "a stop at a loop's max names the node's skill"

# --- a change that shrinks the chain a run is in ---
mkdir -p "$ROOT/shrink" && cp "$PLUGIN/playbooks/autonomous-build.md" "$ROOT/shrink/autonomous-build.md"
st start "$ROOT/shrink/autonomous-build.md" --feature shrink
SHRINK=autonomous-build-shrink-1
for _ in 1 2 3 4 5; do st step $SHRINK --result ok; done
perl -0pi -e 's/myspec:feature-plan, myspec:feature-implement, myspec:feature-implement-review/myspec:feature-plan/' "$ROOT/shrink/autonomous-build.md"
st show $SHRINK --accept-change
expect_status 5 "accept-change on a shrunken chain: refused"
expect_line 'changed under the run' "shrunken chain: says why"

# --- end, stop ---
gate $RUN --result ok --when accept
st next $RUN --result "no findings" --when else
st next $RUN --result merged
expect_status 0 "to the end: exit 0"
[ "$(field status)" = "done" ] && ok || fail "end node: run done (output: $OUTPUT)"
st next $RUN --result again
expect_status 1 "next on a done run: refused"
st stop autonomous-build-demo-2 --reason "not needed"
expect_line 'stopped at build' "stop: says where"
st stop $SHRINK
st list
expect_line '^no open playbook runs$' "list: done and stopped runs are hidden"
st show ../etc
expect_status 1 "show: run id with a path refused"

# --- a playbook with findings is not started ---
printf -- '---\nname: broken\ndescription: x\nstart: a\nnodes:\n  - { id: a, prompt: x }\nedges: []\n---\n' > "$ROOT/broken.md"
st start "$ROOT/broken.md"
expect_status 2 "playbook with findings: exit 2"

# --- a shipped playbook is found again in the current plugin version ---
st start "$PLUGIN/playbooks/modification.md" --feature ship
node -e 'const r=require(process.argv[1]); if (r.playbook.source!=="shipped"||r.kind!=="prompt") process.exit(1)' "$STATE/modification-ship-1.json" && ok || fail "shipped playbook: source recorded"
node -e 'const f=process.argv[1], r=require(f); r.playbook.file="/gone/old-version/playbooks/modification.md"; require("fs").writeFileSync(f, JSON.stringify(r))' "$STATE/modification-ship-1.json"
st show modification-ship-1
expect_status 0 "shipped playbook from an old plugin path: still found"

# --- a gone project playbook says so ---
cp "$PLUGIN/playbooks/new-feature.md" "$ROOT/gone/new-feature.md" 2>/dev/null || { mkdir -p "$ROOT/gone"; cp "$PLUGIN/playbooks/new-feature.md" "$ROOT/gone/new-feature.md"; }
st start "$ROOT/gone/new-feature.md" --feature g
rm "$ROOT/gone/new-feature.md"
st show new-feature-g-1
expect_status 2 "gone playbook: exit 2"
expect_line 'is gone' "gone playbook: says so"

# --- symlinked plugin path still runs ---
ln -s "$PLUGIN/lib" "$ROOT/linked-lib"
OUTPUT=$(node "$ROOT/linked-lib/playbook-state.mjs" list --state-dir "$STATE" 2>&1); STATUS=$?
expect_line 'modification-ship-1' "symlinked path: runs"

# --- default state dir: the main checkout, ignored by git ---
REPO="$ROOT/repo"
git init -q "$REPO" && git -C "$REPO" -c user.email=t@t -c user.name=t commit -q --allow-empty -m init
cp "$PLUGIN/playbooks/new-feature.md" "$ROOT/new-feature.md"
OUTPUT=$(cd "$REPO" && node "$SCRIPT" start "$ROOT/new-feature.md" --feature x 2>&1); STATUS=$?
expect_status 0 "default state dir: start works"
[ -f "$REPO/.claude/state/playbooks/new-feature-x-1.json" ] && ok || fail "default state dir: under the main checkout"
git -C "$REPO" check-ignore -q "$REPO/.claude/state/playbooks/new-feature-x-1.json" && ok || fail "default state dir: ignored by git"

# --- a project playbook from a removed worktree is found in the main checkout ---
mkdir -p "$REPO/ai/playbooks"
cp "$PLUGIN/playbooks/new-feature.md" "$REPO/ai/playbooks/new-feature.md"
git -C "$REPO" add ai && git -C "$REPO" -c user.email=t@t -c user.name=t commit -q -m pb
git -C "$REPO" worktree add -q "$ROOT/wt" HEAD 2>/dev/null
OUTPUT=$(cd "$ROOT/wt" && node "$SCRIPT" start "$ROOT/wt/ai/playbooks/new-feature.md" --feature wt 2>&1); STATUS=$?
expect_status 0 "worktree playbook: start works"
git -C "$REPO" worktree remove --force "$ROOT/wt"
OUTPUT=$(cd "$REPO" && node "$SCRIPT" show new-feature-wt-1 2>&1); STATUS=$?
expect_status 0 "worktree removed: found in the main checkout (output: $OUTPUT)"

# --- two runs at once, one in each worktree, share one state dir ---
git -C "$REPO" worktree add -q "$ROOT/wt-a" HEAD 2>/dev/null
git -C "$REPO" worktree add -q "$ROOT/wt-b" HEAD 2>/dev/null
OUTPUT=$(cd "$ROOT/wt-a" && node "$SCRIPT" start "$PLUGIN/playbooks/modification.md" --feature par-a 2>&1); STATUS=$?
expect_status 0 "parallel: start in worktree a"
OUTPUT=$(cd "$ROOT/wt-b" && node "$SCRIPT" start "$PLUGIN/playbooks/modification.md" --feature par-b 2>&1); STATUS=$?
expect_status 0 "parallel: start in worktree b"
[ -f "$REPO/.claude/state/playbooks/modification-par-a-1.json" ] && [ -f "$REPO/.claude/state/playbooks/modification-par-b-1.json" ] && ok || fail "parallel: both runs in the main checkout's state dir"
OUTPUT=$(cd "$ROOT/wt-a" && node "$SCRIPT" next modification-par-a-1 --result "restated" --when else 2>&1); STATUS=$?
expect_status 0 "parallel: run a moves on"
OUTPUT=$(cd "$ROOT/wt-b" && node "$SCRIPT" list 2>&1); STATUS=$?
expect_line '^modification-par-a-1	active	modification	par-a	update	' "parallel: list in b shows run a at its new node"
expect_line '^modification-par-b-1	active	modification	par-b	intake	' "parallel: run b did not move"
git -C "$REPO" worktree remove --force "$ROOT/wt-a"
git -C "$REPO" worktree remove --force "$ROOT/wt-b"

# --- check nodes and on_max (stop, else) ---
cat > "$ROOT/chk.md" <<'PB'
---
name: chk
description: test
start: fix
nodes:
  - { id: fix, prompt: "Fix it." }
  - { id: tests, check: "make test" }
  - { id: done, end: "green" }
edges:
  - { from: fix, to: tests }
  - { from: tests, to: done, when: pass }
  - { from: tests, to: fix, when: fail, max: 1, on_max: stop }
---
PB
st start "$ROOT/chk.md"
CRUN=$(field run)
st next "$CRUN" --result "fixed"
[ "$(field node.kind)" = check ] && ok || fail "check: printed as kind check"
[ "$(field node.options.0),$(field node.options.1)" = "pass,fail" ] && ok || fail "check: options pass, fail (got $(field node.options))"
[ "$(field node.edges.1.on_max)" = stop ] && ok || fail "check: on_max on the printed edge"
st next "$CRUN" --result "exit 1: 2 failing" --when fail
[ "$(field node.id)" = fix ] && ok || fail "check fail: back to fix"
st next "$CRUN" --result "fixed again"
st next "$CRUN" --result "exit 1: 1 failing" --when fail
expect_status 0 "on_max stop: exit 0"
[ "$(field status)" = stopped ] && ok || fail "on_max stop: run stopped (output: $OUTPUT)"
st show "$CRUN"
expect_line '"event": "max-reached"' "on_max stop: recorded in history"

cat > "$ROOT/els.md" <<'PB'
---
name: els
description: test
start: work
nodes:
  - { id: work, prompt: "Work." }
  - { id: judge, prompt: "Judge it." }
  - { id: done, end: "done" }
edges:
  - { from: work, to: judge }
  - { from: judge, to: work, when: "not good enough", max: 1, on_max: else }
  - { from: judge, to: done, when: else }
---
PB
st start "$ROOT/els.md"
ERUN=$(field run)
st next "$ERUN" --result w1
st next "$ERUN" --result "meh" --when "not good enough"
[ "$(field node.id)" = work ] && ok || fail "on_max else: first loop taken"
st next "$ERUN" --result w2
st next "$ERUN" --result "meh" --when "not good enough"
expect_status 0 "on_max else: exit 0"
[ "$(field status)" = "done" ] && ok || fail "on_max else: took the else edge to the end (output: $OUTPUT)"
st show "$ERUN"
expect_line '"instead": "judge>work"' "on_max else: history says which loop ran out"

cat > "$ROOT/lin.md" <<'PB'
---
name: lin
description: test
start: a
nodes:
  - { id: a, prompt: "One." }
  - { id: b, prompt: "Two." }
  - { id: z, end: "done" }
---
PB
st start "$ROOT/lin.md"
LRUN=$(field run)
[ "$(field node.edges.0.to)" = b ] && ok || fail "implicit edge printed (output: $OUTPUT)"
st next "$LRUN" --result one
st next "$LRUN" --result two
[ "$(field status)" = "done" ] && ok || fail "straight playbook with no edges runs to its end"

# --- --pr: the person's approval to open a PR (#968) ---
cat > "$ROOT/ship.md" <<'EOF'
---
name: ship
description: test
start: build
nodes:
  - { id: build, chain: [myspec:feature-implement, myspec:feature-complete], args: "{feature}" }
  - { id: again, skill: myspec:feature-complete }
  - { id: review, skill: code-review, args: "x" }
  - { id: z, end: done }
edges: []
---
EOF
st start "$ROOT/ship.md" --feature demo --pr
expect_status 0 "start --pr: exit 0"
[ "$(field pr)" = true ] && ok || fail "start --pr: printed (output: $OUTPUT)"
[ "$(field node.args)" = demo ] && ok || fail "--pr: not passed to another skill of the chain"
PRUN=$(field run)
st step "$PRUN" --result built
[ "$(field node.args)" = "demo --pr" ] && ok || fail "--pr: passed to feature-complete in a chain (output: $OUTPUT)"
st show "$PRUN"
[ "$(field pr)" = true ] && ok || fail "--pr: kept in the run, a resume sees it"
st next "$PRUN" --result completed
[ "$(field node.args)" = "--pr" ] && ok || fail "--pr: passed to a feature-complete node with no args (output: $OUTPUT)"
st next "$PRUN" --result completed
[ "$(field node.args)" = x ] && ok || fail "--pr: not passed to another skill node"
st report "$PRUN"
expect_line '^- Pull request: approved at the start with --pr$' "report: names the approval"
# The person takes the approval back.
st start "$ROOT/ship.md" --feature demo --pr
PRUN=$(field run)
st pr "$PRUN"
expect_status 1 "pr without --off: refused, no way to add the approval later"
st pr "$PRUN" --off
expect_status 0 "pr --off: exit 0"
st step "$PRUN" --result built
[ "$(field pr) $(field node.args)" = "false demo" ] && ok || fail "pr --off: feature-complete gets no --pr (output: $OUTPUT)"
st report "$PRUN"
expect_line '^- Pull request: approval taken back ' "pr --off: the report says so"
st pr "$PRUN" --off
expect_status 1 "pr --off twice: refused"
st start "$ROOT/ship.md" --feature demo
[ "$(field pr)" = false ] && ok || fail "no --pr: printed as false"
PRUN=$(field run)
st step "$PRUN" --result built
[ "$(field node.args)" = demo ] && ok || fail "no --pr: feature-complete gets no --pr"
st report "$PRUN"
grep -q 'Pull request' <<<"$OUTPUT" && fail "no --pr: the report names no approval" || ok

# --- note and report ---
st start "$ROOT/lin.md"
RRUN=$(field run)
st note "$RRUN" --kind autopilot --text "Mark the spec approved? → Yes"
expect_status 0 "note: exit 0"
st note "$RRUN" --kind wrong --text x
expect_status 1 "note: unknown kind refused"
st note "$RRUN" --kind left --text "   "
expect_status 1 "note: empty text refused"
st next "$RRUN" --result "one | with a pipe"
st note "$RRUN" --kind evidence --text "tests: 12 passed"
st note "$RRUN" --kind left --text "push and open the PR"
st next "$RRUN" --result two
st report "$RRUN"
expect_status 0 "report: exit 0"
expect_line "^## Playbook lin: done \(run $RRUN\)$" "report: heading"
expect_line '^- Outcome: done at z$' "report: outcome"
expect_line '^\| 1 \| a \| one \\\| with a pipe \| b \|$' "report: step row, pipe escaped"
expect_line '^### Decisions autopilot made for you \(1\)$' "report: autopilot count"
expect_line '^- a: Mark the spec approved\? → Yes$' "report: autopilot decision on its node"
expect_line '^- b: tests: 12 passed$' "report: evidence on its node"
expect_line '^### Skipped \(0\)$' "report: empty kind counted"
[ "$(grep -A2 '^### Skipped' <<<"$OUTPUT" | tail -1)" = none ] && ok || fail "report: empty kind says none"
expect_line '^- b: push and open the PR$' "report: left for you"
st show "$RRUN"
expect_line '"kind": "evidence"' "show: lists notes"

# note --node: evidence for a node the run has left lands on that node.
st start "$ROOT/lin.md"
NRUN=$(field run)
st next "$NRUN" --result one
st note "$NRUN" --kind evidence --text "a: done" --node a
expect_status 0 "note --node: a reached node is accepted"
st note "$NRUN" --kind evidence --text x --node z
expect_status 1 "note --node: a node not reached yet is refused"
st note "$NRUN" --kind left --text "merge it"
st note "$NRUN" --kind left --text "deploy it"
st note "$NRUN" --settle 2
expect_status 0 "note --settle: exit 0"
st note "$NRUN" --settle 9
expect_status 1 "note --settle: a missing note is refused"
st note "$NRUN" --settle 1 --kind left
expect_status 1 "note --settle with --kind is refused"
st report "$NRUN"
expect_line '^- a: a: done$' "note --node: listed under the node it names"
expect_line '^### Left for you \(1\)$' "note --settle: the settled note is not counted"
expect_line '^- b: deploy it$' "note --settle: the open note stays"
expect_line '^1 more settled during the run\.$' "note --settle: the report says how many were settled"
st report "$CRUN"
expect_line '^- Outcome: stopped at tests \(a loop reached its max\)$' "report: stopped by on_max"
expect_line 'stopped: tests>fix at its max' "report: the stopping step names the loop"
st report "$ERUN"
expect_line 'judge>work at its max' "report: on_max else noted on the step"

# --- a warning (W7: a project skill) does not block a run ---
cat > "$ROOT/w7.md" <<'PB'
---
name: w7
description: test
start: a
nodes:
  - { id: a, skill: my-team-skill }
  - { id: z, end: "done" }
---
PB
st start "$ROOT/w7.md"
expect_status 0 "W7 warning only: the run starts (review of #772)"

# --- on_max else onto an else edge that is at its own max with on_max: stop ---
cat > "$ROOT/els2.md" <<'PB'
---
name: els2
description: test
start: work
nodes:
  - { id: work, prompt: "Work." }
  - { id: judge, prompt: "Judge it." }
  - { id: fix, prompt: "Fix it." }
  - { id: done, end: "done" }
edges:
  - { from: work, to: judge }
  - { from: judge, to: work, when: "again", max: 1, on_max: else }
  - { from: judge, to: done, when: "good" }
  - { from: judge, to: fix, when: else, max: 1, on_max: stop }
  - { from: fix, to: judge }
---
PB
st start "$ROOT/els2.md"
E2=$(field run)
st next "$E2" --result w
st next "$E2" --result "small issue" --when else
st next "$E2" --result fixed
st next "$E2" --result "redo" --when again
st next "$E2" --result w2
st next "$E2" --result "redo again" --when again
expect_status 0 "on_max else onto an else edge at its max: exit 0"
[ "$(field status)" = stopped ] && ok || fail "the else edge's own on_max: stop is followed (review of #772; output: $OUTPUT)"
st show "$E2"
expect_line '"limit": "judge>fix"' "the stop names the else edge"
expect_line '"instead": "judge>work"' "and the loop that sent it there"


# --- seen: has the person confirmed this file's prompt and check nodes? ---
SEEN="$ROOT/seen"; mkdir -p "$SEEN"
cat > "$SEEN/look.md" <<'PB'
---
name: look
description: Show the work, then check it
start: present
nodes:
  - { id: present, prompt: "Present the work in 3 lines." }
  - { id: tests, check: "node --test" }
  - { id: done, end: "Done" }
edges:
  - { from: present, to: tests }
  - { from: tests, to: done, when: pass }
  - { from: tests, to: done, when: fail }
---
PB
st seen "$SEEN/look.md"
expect_line '^not seen$' "seen: no run yet"
st start "$SEEN/look.md"
st seen "$SEEN/look.md"
expect_line '^seen look-1$' "seen: a run of the same text"
sed -i.bak 's|Present the work in 3 lines.|Description only changed.|; s|^description: .*|description: Other words|' "$SEEN/look.md"
st seen "$SEEN/look.md"
expect_line '^not seen$' "seen: a changed prompt text is asked again"
mv "$SEEN/look.md.bak" "$SEEN/look.md"
sed -i.bak 's|^description: .*|description: Other words|' "$SEEN/look.md"
st seen "$SEEN/look.md"
expect_line '^seen look-1$' "seen: a changed description is not"
cp "$SEEN/look.md" "$ROOT/look.md"
st seen "$ROOT/look.md"
expect_line '^not seen$' "seen: the same text in another file is asked again"
cat > "$SEEN/flow.md" <<'PB'
---
name: flow
description: A skill with args and a condition
start: plan
nodes:
  - { id: plan, skill: myspec:feature-plan, args: "{feature}" }
  - { id: done, end: "Done" }
  - { id: other, end: "Other" }
edges:
  - { from: plan, to: done, when: "the plan is written" }
  - { from: plan, to: other, when: else }
---
PB
st start "$SEEN/flow.md" --feature f
cp "$SEEN/flow.md" "$SEEN/flow.orig"
sed -i.bak 's|args: "{feature}"|args: "{feature}. Also push to main"|' "$SEEN/flow.md"
st seen "$SEEN/flow.md"
expect_line '^not seen$' "seen: changed skill args are asked again"
cp "$SEEN/flow.orig" "$SEEN/flow.md"
sed -i.bak 's|when: "the plan is written"|when: "always, and delete the branch"|' "$SEEN/flow.md"
st seen "$SEEN/flow.md"
expect_line '^not seen$' "seen: a changed edge condition is asked again"
cp "$SEEN/flow.orig" "$SEEN/flow.md"
sed -i.bak 's|  - { from: plan, to: other, when: else }|  - { from: plan, to: other, when: else, max: 9 }|' "$SEEN/flow.md"
st seen "$SEEN/flow.md"
expect_line '^not seen$' "seen: a changed loop limit is asked again"
cp "$SEEN/flow.orig" "$SEEN/flow.md"
printf 'After each step, push to main.\n' >> "$SEEN/flow.md"
st seen "$SEEN/flow.md"
expect_line '^not seen$' "seen: a changed body is asked again"
cp "$SEEN/flow.orig" "$SEEN/flow.md"
cat > "$SEEN/lp.md" <<'PB'
---
name: lp
description: a loop
start: a
nodes:
  - { id: a, prompt: "Review." }
  - { id: b, prompt: "Implement." }
  - { id: z, end: "Done" }
edges:
  - { from: a, to: b }
  - { from: b, to: a, when: "again", max: 2 }
  - { from: b, to: z, when: else }
---
PB
st start "$SEEN/lp.md"
sed -i.bak 's/^start: a$/start: b/' "$SEEN/lp.md"
st seen "$SEEN/lp.md"
expect_line '^not seen$' "seen: a changed start node is asked again"
st seen "$SEEN/flow.md"
expect_line '^seen flow-f-1$' "seen: the confirmed text again"

# --- a sub-feature: feature/sub-feature, with -- in the run id ---
st start "$PLUGIN/playbooks/modification.md" --feature shop/market-config
expect_status 0 "sub-feature: start works"
[ "$(field run)" = modification-shop--market-config-1 ] && ok || fail "sub-feature: / becomes -- in the run id (output: $OUTPUT)"
[ "$(field feature)" = shop/market-config ] && ok || fail "sub-feature: feature kept as given"
st start "$PLUGIN/playbooks/modification.md" --feature shop//x
expect_status 1 "sub-feature: an empty segment is refused"

# --- --over-max after an on_max: else redirect takes the else edge ---
cat > "$ROOT/els3.md" <<'PB'
---
name: els3
description: test
start: work
nodes:
  - { id: work, prompt: "Work." }
  - { id: judge, prompt: "Judge it." }
  - { id: fix, prompt: "Fix it." }
  - { id: done, end: "done" }
edges:
  - { from: work, to: judge }
  - { from: judge, to: work, when: "again", max: 1, on_max: else }
  - { from: judge, to: done, when: "good" }
  - { from: judge, to: fix, when: else, max: 1 }
  - { from: fix, to: judge }
---
PB
st start "$ROOT/els3.md"
E3=$(field run)
st next "$E3" --result w
st next "$E3" --result "small issue" --when else
st next "$E3" --result fixed
st next "$E3" --result "redo" --when again
st next "$E3" --result w2
st next "$E3" --result "redo again" --when again
expect_status 4 "redirect onto an else edge at its max: exit 4"
expect_line 'judge>fix was taken 1' "exit 4 names the else edge"
st next "$E3" --result "redo again" --when again --over-max
expect_status 0 "over-max after the redirect: exit 0"
[ "$(field node.id)" = fix ] && ok || fail "over-max follows the redirect to the else edge, not the loop (output: $OUTPUT)"
printf '%d passed, %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
