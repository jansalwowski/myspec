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
RUNS="$ROOT/runs.jsonl"

PASS=0
FAIL=0
ok()   { PASS=$((PASS + 1)); }
fail() { FAIL=$((FAIL + 1)); printf 'FAIL  %s\n' "$1" >&2; }
expect_status() { if [ "$STATUS" = "$1" ]; then ok; else fail "$2 (exit $STATUS, want $1; output: $OUTPUT)"; fi; }
expect_line()   { if grep -Eq -- "$1" <<<"$OUTPUT"; then ok; else fail "$2 (no match: $1; output: $OUTPUT)"; fi; }
expect_none()   { if grep -Eq -- "$1" <<<"$OUTPUT"; then fail "$2 (unexpected: $1)"; else ok; fi; }
ex() { OUTPUT=$(node "$SCRIPT" "$@" --runs "$RUNS" 2>&1); STATUS=$?; }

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

# --- sessions ---
ex sessions
expect_status 0 "sessions: exit 0"
expect_line '^aaaaaaaa	' "sessions: the session with stages"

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
ex draft last --name my-way
expect_status 0 "draft: exit 0"
printf '%s\n' "$OUTPUT" > "$ROOT/my-way.md"
OUTPUT=$(node "$CHECK" "$ROOT/my-way.md" 2>&1); STATUS=$?
expect_status 0 "draft: passes playbook-check"
OUTPUT=$(cat "$ROOT/my-way.md")
expect_line '^start: requirements$' "draft: starts at the first stage"
expect_line '^  - \{ id: build, chain: \[myspec:feature-spec, myspec:feature-spec-review, myspec:feature-plan, myspec:feature-implement\], args: "\{feature\}", autopilot: true \}$' "draft: a stage and the pipeline skills nested under it are an autopilot chain"
expect_line '^  - \{ id: mockup, skill: myspec:feature-mockup, args: "\{feature\}" \}$' "draft: a stage the person spoke in stays a skill node"
expect_line '^  - \{ from: root-cause-debugging, to: code-review, when: "the person asks for another round", max: 3 \}$' "draft: repeated pair is a loop with max"
expect_line '^  - \{ from: root-cause-debugging, to: complete, when: else \}$' "draft: loop exit is the else edge"
expect_line 'typed most after code-review' "draft: gate hint"
ex draft cccccccc --name two-loops
printf '%s\n' "$OUTPUT" > "$ROOT/two-loops.md"
expect_line 'from: plan, to: research, when: "the person asks for another round", max: 2' "two loops: first back edge"
expect_line 'from: plan, to: update, when: "the person asks to go back to update", max: 2' "two loops: second back edge kept"
OUTPUT=$(node "$CHECK" "$ROOT/two-loops.md" 2>&1); STATUS=$?
expect_status 0 "two loops: passes playbook-check"
ex draft last --name Bad
expect_status 1 "draft: bad name refused"
ex draft last
expect_status 1 "draft: name required"

# --- no runs file ---
OUTPUT=$(node "$SCRIPT" sessions --runs "$ROOT/none.jsonl" 2>&1); STATUS=$?
expect_status 2 "missing runs file: exit 2"
expect_line 'written when a session ends' "missing runs file: says when it appears"

printf '%d passed, %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
