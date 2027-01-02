#!/usr/bin/env bash
# Tests for lib/playbook-extract.mjs: a draft playbook from one session's
# skill runs in runs.jsonl (friction-scan records).
#
# Usage: playbook-extract.test.sh [path-to-script]

set -uo pipefail

HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
SCRIPT="${1:-$HERE/../playbook-extract.mjs}"
CHECK="$HERE/../playbook-check.mjs"

if [ ! -f "$SCRIPT" ]; then
  echo "FATAL: script not found: $SCRIPT" >&2
  exit 1
fi

ROOT=$(cd "$(mktemp -d)" && pwd -P)
trap 'rm -rf "$ROOT"' EXIT
mkdir -p "$ROOT/state/metrics" "$ROOT/state/playbooks"
RUNS="$ROOT/state/metrics/runs.jsonl"

PASS=0
FAIL=0
ok()   { PASS=$((PASS + 1)); }
fail() { FAIL=$((FAIL + 1)); printf 'FAIL  %s\n' "$1" >&2; }
expect_status() { if [ "$STATUS" = "$1" ]; then ok; else fail "$2 (exit $STATUS, want $1; output: $OUTPUT)"; fi; }
expect_line()   { if grep -Eq -- "$1" <<<"$OUTPUT"; then ok; else fail "$2 (no match: $1; output: $OUTPUT)"; fi; }
expect_none()   { if grep -Eq -- "$1" <<<"$OUTPUT"; then fail "$2 (unexpected: $1)"; else ok; fi; }
ex() { OUTPUT=$(node "$SCRIPT" "$@" --runs "$RUNS" 2>&1); STATUS=$?; }
# exo: stdout in OUTPUT, stderr in ERR.
exo() { OUTPUT=$(node "$SCRIPT" "$@" --runs "$RUNS" 2>"$ROOT/err"); STATUS=$?; ERR=$(cat "$ROOT/err"); }

# rec <session> <n> <minute> <skill> <trigger> <feature-json> <turns>
rec() { printf '{"schema":1,"kind":"skill","id":"%s:t%s","session":"%s","start":"2026-12-01T10:%s:00Z","end":"2026-12-01T10:%s:30Z","skill":"%s","trigger":"%s","feature":%s,"turns":%s}\n' "$1" "$2" "$1" "$3" "$3" "$4" "$5" "$6" "$7"; }

S1=aaaaaaaa-0000-0000-0000-000000000001
S2=bbbbbbbb-0000-0000-0000-000000000002
{
  rec $S1 1 01 myspec:bootstrap model null 0
  rec $S1 2 02 myspec:feature-requirements user-slash '"inv"' 3
  rec $S1 3 03 feature-mockup model '"inv"' 4
  rec $S1 4 04 myspec:feature-spec user-slash '"inv"' 0
  rec $S1 5 05 myspec:feature-spec-review nested '"inv"' 0
  rec $S1 6 06 code-review nested null 0
  rec $S1 7 07 myspec:feature-plan nested '"inv"' 0
  rec $S1 8 08 myspec:feature-plan nested '"inv"' 0
  rec $S1 9 09 myspec:feature-implement nested '"inv"' 0
  rec $S1 10 10 code-review user-slash null 2
  rec $S1 10 10 code-review user-slash null 5
  # Re-recorded with schema 2: its earlier end is the right one (turns tell).
  rec $S1 13 13 myspec:root-cause-debugging model null 1 | sed 's/"schema":1/"schema":2/'
  rec $S1 13 13 myspec:WRONG model null 1 | sed 's/10:13:30Z/10:59:30Z/'
  rec $S1 16 16 myspec:playbook user-slash null 0
  printf '{"schema":1,"kind":"skill","id":"x:t99","session":"%s","start":null,"end":null,"skill":"code-review","trigger":"model","turns":0}\n' $S1
  rec $S1 11 11 myspec:root-cause-debugging model null 1
  rec $S1 12 12 code-review user-slash null 2
  rec $S1 13 13 myspec:root-cause-debugging model null 1
  rec $S1 14 14 code-review user-slash null 0
  rec $S1 15 15 myspec:feature-complete user-slash '"inv"' 1
  printf '{"schema":1,"kind":"session","session":"%s","start":"x","end":"y"}\n' $S1
  printf 'not json\n'
  rec $S2 1 30 myspec:bootstrap model null 0
  rec $S2 2 31 code-review subagent null 0
} > "$RUNS"

S3=cccccccc-0000-0000-0000-000000000003
{
  rec $S3 1 01 myspec:research user-slash null 1
  rec $S3 2 02 myspec:feature-update model '"x"' 1
  rec $S3 3 03 myspec:feature-plan model '"x"' 1
  rec $S3 4 04 myspec:research model null 1
  rec $S3 5 05 myspec:feature-update model '"x"' 1
} >> "$RUNS"

# A session that ran a playbook: the skills it invoked are nested.
S4=99999999-0000-0000-0000-000000000004
S5=88888888-0000-0000-0000-000000000005
{
  rec $S4 1 00 myspec:playbook user-slash null 0
  rec $S4 2 00 myspec:bootstrap nested null 0
  rec $S4 3 00 demo-notes nested null 0
  # feature-implement (a node) calls implement-phase: a helper, not a node.
  printf '{"schema":1,"kind":"skill","id":"%s:t4","session":"%s","start":"2026-12-01T10:00:31Z","end":"2026-12-01T10:00:50Z","skill":"myspec:feature-implement","trigger":"nested","feature":null,"turns":0}\n' $S4 $S4
  printf '{"schema":1,"kind":"skill","id":"%s:t5","session":"%s","start":"2026-12-01T10:00:35Z","end":"2026-12-01T10:00:40Z","skill":"implement-phase","trigger":"nested","feature":null,"turns":0}\n' $S4 $S4
  printf '{"schema":1,"kind":"skill","id":"%s:t6","session":"%s","start":"2026-12-01T10:00:00Z","end":"2026-12-01T10:00:55Z","skill":"myspec:playbook","trigger":"user-slash","feature":null,"turns":0}\n' $S4 $S4
  rec $S5 1 01 code-review user-slash null 2
  rec $S5 2 02 myspec:feature-plan model null 0
} >> "$RUNS"

# A playbook session with a run file: the metrics windows overlap (a stage
# starts 10 ms before the one before it ends, a model-run skill stays open
# until the session ends), so only the run file says which skills were nodes.
S6=77777777-0000-0000-0000-000000000006
r6() { printf '{"schema":1,"kind":"skill","id":"%s:t%s","session":"%s","start":"2026-11-30T11:%s","end":"2026-11-30T11:%s","skill":"%s","trigger":"%s","feature":null,"turns":0}\n' $S6 "$1" $S6 "$2" "$3" "$4" "$5"; }
{
  r6 1 00:00.000Z 00:30.000Z myspec:playbook user-slash
  r6 2 00:05.000Z 00:20.010Z myspec:root-cause-debugging nested
  r6 3 00:20.000Z 59:00.000Z code-review nested
  r6 4 00:25.000Z 00:26.000Z helper-skill nested
  # cause calls feature-complete as a helper, long before the complete node
  r6 6 00:10.000Z 00:11.000Z myspec:feature-complete nested
  r6 5 30:00.000Z 59:00.000Z myspec:feature-complete nested
} >> "$RUNS"
cat > "$ROOT/fix.md" <<'PB'
---
name: fix
description: Fix
start: cause
nodes:
  - { id: cause, skill: myspec:root-cause-debugging }
  - { id: review, skill: code-review }
  - { id: complete, skill: myspec:feature-complete }
  - { id: z, end: "Done" }
---
PB
# review has no skill key, as a run file from before beta.4: the playbook file names it.
cat > "$ROOT/state/playbooks/fix-1.json" <<JSON
{"id":"fix-1","playbook":{"name":"fix","source":"project","file":"$ROOT/fix.md"},"started":"2026-11-30T11:00:01Z","history":[
 {"node":"cause","skill":"myspec:root-cause-debugging","result":"x","to":"review","at":"2026-11-30T11:00:20Z"},
 {"node":"review","result":"x","to":"complete","at":"2026-11-30T11:00:40Z"},
 {"node":"complete","skill":"myspec:feature-complete","result":"x","to":"z","at":"2026-11-30T11:31:00Z"}]}
JSON
# Another session's run (started outside this session's playbook window)
# whose node ran helper-skill: not this session's.
cat > "$ROOT/state/playbooks/other-1.json" <<'JSON'
{"id":"other-1","started":"2026-11-30T10:00:00Z","history":[{"node":"h","skill":"helper-skill","result":"x","to":"z","at":"2026-11-30T11:00:27Z"}]}
JSON
# A run stopped at complete before the node ran: the stop is no play.
cat > "$ROOT/state/playbooks/fix-2.json" <<JSON
{"id":"fix-2","playbook":{"name":"fix","source":"project","file":"$ROOT/fix.md"},"started":"2026-11-30T11:00:02Z","history":[
 {"node":"complete","event":"stopped","result":"x","at":"2026-11-30T11:00:27Z"}]}
JSON

# A nested pipeline stage the person answered in is no autopilot hand-off;
# a skill only the person can start (update) is no stage.
S7=66666666-0000-0000-0000-000000000007
{
  rec $S7 1 01 myspec:update user-slash null 2
  rec $S7 2 02 myspec:feature-spec user-slash '"q"' 0
  rec $S7 3 03 myspec:feature-spec-review nested '"q"' 0
  rec $S7 4 04 myspec:feature-plan nested '"q"' 1
  rec $S7 5 05 myspec:feature-implement nested '"q"' 0
  rec $S7 6 06 myspec:feature-implement-review nested '"q"' 0
  rec $S7 7 07 deploy user-slash null 1
} >> "$RUNS"
# deploy is a user skill only the person can start.
mkdir -p "$ROOT/cfg/skills/deploy"
printf -- '---\nname: deploy\ndisable-model-invocation: true\n---\n' > "$ROOT/cfg/skills/deploy/SKILL.md"

# Turns: metrics count one typed turn in every open window. spec-review
# (model) holds plan (nested), which the person answered in; the review node
# ended before the gate the person answered, but its window ran on.
S8=55555555-0000-0000-0000-000000000008
r8() { printf '{"schema":1,"kind":"skill","id":"%s:t%s","session":"%s","start":"2026-11-29T11:%s","end":"2026-11-29T11:%s","skill":"%s","trigger":"%s","feature":null,"turns":%s}\n' $S8 "$1" $S8 "$2" "$3" "$4" "$5" "$6"; }
{
  r8 1 00:00.000Z 09:00.000Z myspec:playbook user-slash 1
  r8 2 01:00.000Z 03:00.000Z myspec:feature-spec-review model 1
  r8 5 01:10.000Z 02:00.010Z myspec:feature-tech-spec-review nested 0
  r8 3 02:00.000Z 03:00.000Z myspec:feature-plan nested 1
  # A helper (no stage) the person answered in: its turns stay with the stage.
  r8 6 03:10.000Z 03:50.000Z myspec:feature-implement model 2
  r8 7 03:20.000Z 03:40.000Z implement-phase nested 2
  r8 4 04:00.000Z 09:00.000Z code-review nested 1
} >> "$RUNS"
cat > "$ROOT/gated.md" <<'PB'
---
name: gated
description: Gated
start: review
nodes:
  - { id: review, skill: code-review }
  - { id: ok, gate: "Commit?", options: [commit, stop] }
  - { id: z, end: "Done" }
edges:
  - { from: review, to: ok }
  - { from: ok, to: z }
---
PB
cat > "$ROOT/state/playbooks/gated-1.json" <<JSON
{"id":"gated-1","playbook":{"name":"gated","source":"project","file":"$ROOT/gated.md"},"started":"2026-11-29T11:00:01Z","history":[
 {"node":"review","skill":"code-review","result":"x","to":"ok","at":"2026-11-29T11:05:00Z"},
 {"node":"ok","result":"The person answered: commit","when":"commit","to":"z","at":"2026-11-29T11:08:00Z"}]}
JSON

# A run started in session A and resumed in session B (rc.1 dogfood test L):
# B's entries belong to B, and a draft of both is one example.
SA=abab0000-0000-0000-0000-00000000000a
SB=cdcd0000-0000-0000-0000-00000000000b
r9() { printf '{"schema":1,"kind":"skill","id":"%s:t%s","session":"%s","start":"2026-11-28T%s","end":"2026-11-28T%s","skill":"%s","trigger":"%s","feature":"due","turns":%s}\n' "$1" "$2" "$1" "$3" "$4" "$5" "$6" "$7"; }
{
  r9 $SA 1 10:00:00.000Z 10:10:00.000Z myspec:playbook user-slash 0
  r9 $SA 2 10:01:00.000Z 10:03:00.000Z myspec:feature-spec nested 0
  r9 $SA 3 10:04:00.000Z 10:06:00.000Z myspec:feature-plan nested 0
  r9 $SB 1 12:00:00.000Z 12:30:00.000Z myspec:playbook user-slash 1
  # The implement window stays open past its node: it holds the gate answer.
  r9 $SB 2 12:01:00.000Z 12:15:30.000Z myspec:feature-implement nested 1
  r9 $SB 3 12:16:00.000Z 12:20:00.000Z myspec:feature-complete nested 0
} >> "$RUNS"
cat > "$ROOT/resumed.md" <<'PB'
---
name: resumed
description: Resumed
start: spec
nodes:
  - { id: spec, skill: myspec:feature-spec, args: "{feature}" }
  - { id: plan, skill: myspec:feature-plan, args: "{feature}" }
  - { id: implement, skill: myspec:feature-implement, args: "{feature}" }
  - { id: ok, gate: "Merge?", options: [merge, stop] }
  - { id: complete, skill: myspec:feature-complete, args: "{feature}" }
  - { id: z, end: "Done" }
edges:
  - { from: spec, to: plan }
  - { from: plan, to: implement }
  - { from: implement, to: ok }
  - { from: ok, to: complete }
  - { from: complete, to: z }
---
PB
cat > "$ROOT/state/playbooks/resumed-due-1.json" <<JSON
{"id":"resumed-due-1","playbook":{"name":"resumed","source":"project","file":"$ROOT/resumed.md"},"started":"2026-11-28T10:00:01Z","history":[
 {"node":"spec","result":"x","to":"plan","at":"2026-11-28T10:03:10Z"},
 {"node":"plan","result":"x","to":"implement","at":"2026-11-28T10:06:10Z"},
 {"node":"implement","result":"x","to":"ok","at":"2026-11-28T12:10:00Z"},
 {"node":"ok","result":"The person answered: merge","when":"merge","to":"complete","at":"2026-11-28T12:15:00Z"},
 {"node":"complete","result":"x","to":"z","at":"2026-11-28T12:20:10Z"}]}
JSON

# A session that only listed playbooks while SB ran (review of #846): it
# worked on no run, so it takes none of SB's entries.
r9 efef0000-0000-0000-0000-00000000000c 1 12:05:00.000Z 12:05:10.000Z myspec:playbook user-slash 0 >> "$RUNS"
# Run X starts in session 1 and goes on in 2; run Y starts in 2 and goes on
# in 3 (review of #846): the 3 sessions are one example, in any order.
X1=a1a10000-0000-0000-0000-000000000001
X2=a2a20000-0000-0000-0000-000000000002
X3=a3a30000-0000-0000-0000-000000000003
r10() { printf '{"schema":1,"kind":"skill","id":"%s:t%s","session":"%s","start":"2026-11-27T%s","end":"2026-11-27T%s","skill":"%s","trigger":"%s","feature":"due","turns":0}\n' "$1" "$2" "$1" "$3" "$4" "$5" "$6"; }
{
  r10 $X1 1 09:00:00.000Z 09:10:00.000Z myspec:playbook user-slash
  r10 $X1 2 09:01:00.000Z 09:02:00.000Z myspec:feature-spec nested
  r10 $X2 1 11:00:00.000Z 11:30:00.000Z myspec:playbook user-slash
  r10 $X2 2 11:04:00.000Z 11:05:30.000Z myspec:feature-plan nested
  r10 $X2 3 11:11:00.000Z 11:14:00.000Z myspec:feature-spec nested
  r10 $X3 1 13:00:00.000Z 13:30:00.000Z myspec:playbook user-slash
  r10 $X3 2 13:04:00.000Z 13:05:00.000Z myspec:feature-plan nested
  r10 $X3 3 13:07:00.000Z 13:08:00.000Z myspec:feature-complete nested
} >> "$RUNS"
cat > "$ROOT/state/playbooks/x-1.json" <<JSON
{"id":"x-1","playbook":{"name":"resumed","source":"project","file":"$ROOT/resumed.md"},"started":"2026-11-27T09:00:01Z","history":[
 {"node":"spec","result":"x","to":"plan","at":"2026-11-27T09:03:00Z"},
 {"node":"plan","result":"x","to":"implement","at":"2026-11-27T11:06:00Z"}]}
JSON
cat > "$ROOT/state/playbooks/y-1.json" <<JSON
{"id":"y-1","playbook":{"name":"resumed","source":"project","file":"$ROOT/resumed.md"},"started":"2026-11-27T11:10:01Z","history":[
 {"node":"spec","result":"x","to":"plan","at":"2026-11-27T11:15:00Z"},
 {"node":"plan","result":"x","to":"implement","at":"2026-11-27T13:06:00Z"},
 {"node":"complete","result":"x","to":"z","at":"2026-11-27T13:09:00Z"}]}
JSON

# --- sessions ---
ex sessions
expect_status 0 "sessions: exit 0"
expect_line '^aaaaaaaa	' "sessions: the session with stages"
expect_line '^aaaaaaaa	[^	]*	12	feature-requirements, ' "sessions: counts and names the stages that stages lists"

# --- a playbook's nodes are stages ---
ex stages 99999999
expect_status 0 "playbook session: has stages"
expect_line '"skill": "demo-notes"' "playbook session: a project skill it ran is kept"
expect_none 'bootstrap' "playbook session: bookkeeping it ran is still left out"
expect_line '"skill": "myspec:feature-implement"' "playbook session: a pipeline node is kept"
expect_none 'implement-phase' "playbook session: a helper a node's skill called is left out"
ex draft 99999999 --name pb
expect_line '^This session ran a playbook\.' "playbook session: the draft points at the run file"
ex stages 77777777
expect_line '"skill": "code-review"' "run file: a node that started inside the previous one is kept"
expect_line '"skill": "myspec:feature-complete"' "run file: a node after the playbook's metrics window is kept"
expect_none 'helper-skill' "run file: a skill no node of this session's runs ran is left out"
[ "$(grep -c '"skill": "myspec:feature-complete"' <<<"$OUTPUT")" = 1 ] && ok || fail "run file: a helper call before its node began, or under a stop event, is left out (output: $OUTPUT)"
ex sessions
expect_line '^77777777	.*	completed$' "run file: the session that ran feature-complete is marked completed"
OUTPUT=$(CLAUDE_CONFIG_DIR="$ROOT/cfg" node "$SCRIPT" draft 66666666 --name answered --runs "$RUNS" 2>&1); STATUS=$?
expect_none 'myspec:update' "a myspec skill only the person can start is left out"
expect_none 'deploy' "a user skill only the person can start is left out"
expect_line '^  - \{ id: build, chain: \[myspec:feature-spec, myspec:feature-spec-review\]' "nested stages with no turns: one chain"
expect_line '^  - \{ id: plan, skill: myspec:feature-plan, args: "\{feature\}" \}$' "a stage the person answered in is a node of its own"
expect_line '^  - \{ id: build-2, chain: \[myspec:feature-implement, myspec:feature-implement-review\], args: "\{feature\}", autopilot: true \}$' "the silent stages after it are an autopilot chain"
expect_none 'chain: \[[^]]*feature-spec-review, myspec:feature-plan' "a stage with turns does not join the chain before it"
ex stages 55555555
node -e 'const o=JSON.parse(process.argv[1]); const t=(k)=>o.stages.find(x=>x.skill===k).turns; if (t("myspec:feature-spec-review")!==0) process.exit(1)' "$OUTPUT" && ok || fail "turns: a top-level window does not count its nested window's turns (output: $OUTPUT)"
node -e 'const o=JSON.parse(process.argv[1]); if (o.stages.find(x=>x.skill==="myspec:feature-plan").turns!==1) process.exit(1)' "$OUTPUT" && ok || fail "turns: the nested window keeps its own turns (output: $OUTPUT)"
node -e 'const o=JSON.parse(process.argv[1]); if (o.stages.find(x=>x.skill==="code-review").turns!==0) process.exit(1)' "$OUTPUT" && ok || fail "turns: a gate answer after the node ended is not the stage's (output: $OUTPUT)"
node -e 'const o=JSON.parse(process.argv[1]); if (o.stages.find(x=>x.skill==="myspec:feature-implement").turns!==2) process.exit(1)' "$OUTPUT" && ok || fail "turns: a helper's turns stay with the stage that ran it (output: $OUTPUT)"
ex draft 88888888 --name tail
expect_none 'typed nothing' "the session's last stage is no autopilot candidate"

# --- stages ---
ex stages aaaaaaaa
expect_status 0 "stages: exit 0"
expect_none 'bootstrap' "stages: bookkeeping left out"
node -e 'const o=JSON.parse(process.argv[1]); const s=o.stages.map(x=>x.skill); if (s[0]!=="myspec:feature-requirements"||s[1]!=="myspec:feature-mockup"||s.filter(x=>x==="myspec:feature-plan").length!==1||o.stages.find(x=>x.skill==="myspec:feature-plan").runs!==2||s.length!==12) process.exit(1)' "$OUTPUT" && ok || fail "stages: order, prefix added, repeats folded, nested dropped (output: $OUTPUT)"
ex stages aaaaaaaa --keep-all
expect_line 'myspec:bootstrap' "keep-all: bookkeeping kept"
ex stages bbbbbbbb
expect_status 1 "session with only bookkeeping and subagent runs: exit 1"
ex stages aaaa
expect_status 1 "short session id: refused"
ex stages dddddddd
expect_status 1 "unknown session: exit 1"
ex stages aaaaaaaa
node -e 'const o=JSON.parse(process.argv[1]); const c=o.stages.find(x=>x.skill==="code-review"); if (c.turns!==5) process.exit(1)' "$OUTPUT" && ok || fail "rewritten record: counted once (output: $OUTPUT)"
expect_none 'myspec:playbook' "playbook skill: left out as bookkeeping"

# --- draft ---
exo draft last --name my-way
expect_status 0 "draft: exit 0"
[[ "$ERR" == *"last is aaaaaaaa; 1 newer session(s) had no stages"* ]] && ok || fail "last: names the newer sessions it passed over (stderr: $ERR)"
printf '%s\n' "$OUTPUT" > "$ROOT/my-way.md"
OUTPUT=$(node "$CHECK" "$ROOT/my-way.md" 2>&1); STATUS=$?
expect_status 0 "draft: passes playbook-check"
OUTPUT=$(cat "$ROOT/my-way.md")
expect_line '^start: requirements$' "draft: starts at the first stage"
expect_line '^  - \{ id: build, chain: \[myspec:feature-spec, myspec:feature-spec-review, myspec:feature-plan, myspec:feature-implement\], args: "\{feature\}", autopilot: true \}$' "draft: a stage and the pipeline skills nested under it are an autopilot chain"
expect_line '^  - \{ id: mockup, skill: myspec:feature-mockup, args: "\{feature\}" \}$' "draft: a stage the person spoke in stays a skill node"
expect_line '^  - \{ from: root-cause-debugging, to: code-review, when: "the person asks for another round", max: 3 \}$' "draft: repeated pair is a loop with max"
expect_line '^  - \{ from: root-cause-debugging, to: complete, when: else \}$' "draft: loop exit is the else edge"
expect_line '^- code-review: the person typed most here \(7 turn\(s\)\): a gate may belong after it\.$' "draft: gate hint"
expect_line '^## How each node was drafted$' "draft: reasons section"
expect_line '^One example: confirm it with more sessions' "draft: one session is one example"
expect_line '^- build: 4 pipeline stages ran with no input' "draft: chain reason"
expect_line '^- root-cause-debugging → code-review: came back 2 time\(s\), so max: 3\.$' "draft: loop reason"
expect_none 'did not run feature-complete' "draft: completed session not flagged"
ex draft cccccccc --name two-loops
printf '%s\n' "$OUTPUT" > "$ROOT/two-loops.md"
expect_line 'from: plan, to: research, when: "the person asks for another round", max: 2' "two loops: first back edge"
expect_line 'from: plan, to: update, when: "the person asks to go back to update", max: 2' "two loops: second back edge kept"
OUTPUT=$(node "$CHECK" "$ROOT/two-loops.md" 2>&1); STATUS=$?
expect_status 0 "two loops: passes playbook-check"
ex draft cccccccc --name lone
expect_line 'did not run feature-complete' "draft: a session without feature-complete is flagged"

# --- several sessions ---
S4=dddddddd-0000-0000-0000-000000000004
{
  rec $S4 1 01 myspec:feature-requirements user-slash '"exp"' 1
  rec $S4 2 02 myspec:feature-spec user-slash '"exp"' 0
  rec $S4 3 03 myspec:feature-spec-review nested '"exp"' 0
  rec $S4 4 04 myspec:feature-plan nested '"exp"' 0
  rec $S4 5 05 myspec:feature-implement nested '"exp"' 0
  rec $S4 6 06 security-review user-slash null 0
  rec $S4 7 07 code-review user-slash null 1
  rec $S4 8 08 myspec:root-cause-debugging model null 1
  rec $S4 9 09 code-review user-slash null 0
  rec $S4 10 10 myspec:root-cause-debugging model null 1
  rec $S4 11 11 code-review user-slash null 0
  rec $S4 12 12 myspec:root-cause-debugging model null 1
  rec $S4 13 13 code-review user-slash null 0
  rec $S4 14 14 myspec:feature-complete user-slash '"exp"' 0
} >> "$RUNS"
ex sessions
expect_line '^dddddddd	.*	completed$' "sessions: completed column"
expect_line '^cccccccc	[^	]*	[^	]*	[^	]*$' "sessions: no completed column for an unfinished session"
OUTPUT=$(node "$SCRIPT" draft aaaaaaaa dddddddd cccccccc --name merged --runs "$RUNS" 2>"$ROOT/err"); STATUS=$?
expect_status 0 "several sessions: exit 0"
printf '%s\n' "$OUTPUT" > "$ROOT/merged.md"
grep -q 'left out cccccccc: no myspec:feature-complete' "$ROOT/err" && ok || fail "several sessions: unfinished one left out, said on stderr ($(cat "$ROOT/err"))"
expect_line '^description: Drafted from 2 sessions;' "several sessions: count in the description"
expect_line '^- security-review: seen in 1 of 2 sessions\.' "several sessions: a stage from one session is flagged"
expect_line '^- mockup: seen in 1 of 2 sessions\.' "several sessions: the other session's own stage is flagged too"
expect_line 'from: root-cause-debugging, to: code-review, when: "the person asks for another round", max: 4' "several sessions: loop takes the highest count"
expect_none '^One example' "several sessions: not one example"
OUTPUT=$(node "$CHECK" "$ROOT/merged.md" 2>&1); STATUS=$?
expect_status 0 "several sessions: the draft passes playbook-check"
ex draft cccccccc dddddddd --name both --any
expect_line '^description: Drafted from 2 sessions;' "--any keeps an unfinished session"
expect_line '^Some of these sessions did not run feature-complete' "--any: the draft says not every session completed (review of #773)"
OUTPUT=$(node "$SCRIPT" draft dddddddd bbbbbbbb --name skip --runs "$RUNS" 2>&1 >/dev/null); STATUS=$?
expect_line 'left out bbbbbbbb: no stages' "a session with no stages is named on stderr (review of #773)"

# A resumed run (rc.1 dogfood test L, bug 2).
ex stages cdcd0000
expect_line '"skill": "myspec:feature-complete"' "resumed run: the later session keeps the node it ran"
OUTPUT=$(tr -d '\n ' <<<"$OUTPUT"); expect_line '"skill":"myspec:feature-implement",[^}]*"turns":0[,}]' "resumed run: the gate answer is not a turn of implement"
ex sessions
expect_line '^cdcd0000	.*	completed$' "resumed run: the later session is completed"
exo draft abab0000 cdcd0000 --name due
expect_status 0 "resumed run: the 2 halves make a draft"
OUTPUT=$ERR; expect_line 'joined abab0000\+cdcd0000' "resumed run: stderr says the halves were joined"
exo draft abab0000 cdcd0000 --name due
expect_line '^Drafted from 1 session' "resumed run: one example, not two"
expect_none 'seen in 1 of' "resumed run: no stage is flagged as seen in only some sessions"
exo draft cdcd0000 abab0000 --name due
OUTPUT=$ERR; expect_line 'joined abab0000\+cdcd0000' "resumed run: the halves are joined in time order, whatever the argument order"

ex stages efef0000
expect_status 1 "a session that only listed playbooks takes no entries of a run it did not work on"
exo draft a1a10000 a3a30000 a2a20000 --name chain
expect_status 0 "chained runs: a draft"
expect_line '^Drafted from 1 session' "chained runs: 3 sessions joined into one example, whatever the order"
OUTPUT=$ERR; expect_line 'joined a1a10000\+a2a20000\+a3a30000' "chained runs: stderr names the 3 sessions in time order"

# Two sessions with the same skills in another order: no loop.
S5=eeeeeeee-0000-0000-0000-000000000005
S6=ffffffff-0000-0000-0000-000000000006
{
  rec $S5 1 01 myspec:feature-spec user-slash '"o"' 1
  rec $S5 2 02 code-review user-slash null 1
  rec $S5 3 03 myspec:feature-plan user-slash '"o"' 1
  rec $S5 4 04 myspec:feature-complete user-slash '"o"' 0
  rec $S6 1 01 code-review user-slash null 1
  rec $S6 2 02 myspec:feature-spec user-slash '"o"' 1
  rec $S6 3 03 myspec:feature-plan user-slash '"o"' 1
  rec $S6 4 04 myspec:feature-complete user-slash '"o"' 0
} >> "$RUNS"
ex draft eeeeeeee ffffffff --name order
expect_none 'another round' "reordered sessions: no loop (review of #773)"
expect_line 'seen in 1 of 2 sessions' "reordered sessions: the moved stage is flagged"
ex draft cccccccc bbbbbbbb --name none
expect_status 1 "no finished session: exit 1"
expect_line 'add --any' "no finished session: says how"
ex draft last --name Bad
expect_status 1 "draft: bad name refused"
ex draft last
expect_status 1 "draft: name required"

# --- no runs file ---
OUTPUT=$(node "$SCRIPT" sessions --runs "$ROOT/none.jsonl" 2>&1); STATUS=$?
expect_status 2 "missing runs file: exit 2"
expect_line 'written when a session ends' "missing runs file: says when it appears"


# --- an autopilot hand-off to feature-complete counts as a completed session ---
S9=abcdef01-0000-0000-0000-000000000009
{
  rec $S9 1 40 myspec:feature-implement user-slash '"auto"' 0
  rec $S9 2 45 myspec:feature-complete nested '"auto"' 0
} >> "$RUNS"
ex draft abcdef01 --name auto
expect_status 0 "nested feature-complete: the session counts as completed"
ex sessions
expect_line '^abcdef01	.*	completed$' "nested feature-complete: sessions marks it completed"
printf '%d passed, %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
