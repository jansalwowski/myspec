#!/usr/bin/env bash
# Regression fixture for friction-scan/stats.mjs, the runs.jsonl summariser.
#
# The summary is only worth reading if a resumed session counts once, a
# range excludes what is outside it, and a damaged line cannot take the
# report down. Records are written by hand here so each number below can be
# checked against the input.
#
# Usage: friction-stats.test.sh [path-to-stats.mjs]

set -uo pipefail

HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
SCRIPT="${1:-$HERE/../friction-scan/stats.mjs}"
[ -f "$SCRIPT" ] || { echo "FATAL: script not found: $SCRIPT" >&2; exit 1; }

ROOT=$(cd "$(mktemp -d)" && pwd -P)
REPO="$ROOT/repo"
trap 'rm -rf "$ROOT"' EXIT
mkdir -p "$REPO/.claude/state/metrics"
git -C "$REPO" init -q -b main
echo '{ "aiDir": ".ai" }' > "$REPO/.myspec.json"
RUNS="$REPO/.claude/state/metrics/runs.jsonl"
unset MYSPEC_DISABLE_METRICS DO_NOT_TRACK

PASS=0
FAIL=0
ok()   { PASS=$((PASS + 1)); }
fail() { FAIL=$((FAIL + 1)); printf 'FAIL  %s\n' "$1" >&2; }
run() { OUTPUT=$(cd "$REPO" && node "$SCRIPT" "$@" 2>&1); STATUS=$?; }
check() { if jq -e "$1" >/dev/null 2>&1 <<<"$OUTPUT"; then ok; else fail "$2 (jq: $1)"; fi; }
expect_line() { if grep -Eq -- "$1" <<<"$OUTPUT"; then ok; else fail "$2 (no line matching: $1)"; fi; }

NOW=$(node -e 'console.log(new Date().toISOString())')
OLD=2020-01-01T00:00:00.000Z

# skill <id> <skill> <active_ms> <out tokens> <status json> <fix rounds> <hook blocks json> [end]
skill() { printf '{"schema":1,"kind":"skill","id":"%s","session":"s","start":"%s","end":"%s","active_ms":%s,"skill":"%s","tokens":{"in":1,"out":%s,"cache_read":10,"cache_write":0},"subagent_status":%s,"fix_rounds":%s,"hook_blocks":%s}\n' "$1" "${8:-$NOW}" "${8:-$NOW}" "$3" "$2" "$4" "$5" "$6" "$7"; }
session() { printf '{"schema":1,"kind":"session","id":"%s:session","session":"%s","start":"%s","end":"%s","active_ms":%s,"tokens":{"in":1,"out":%s,"cache_read":0,"cache_write":0},"fix_rounds":%s,"hook_blocks":%s}\n' "$1" "$1" "${6:-$NOW}" "${6:-$NOW}" "$2" "$3" "$4" "$5"; }

# ── 0. nothing recorded yet ──
run
[ "$STATUS" -eq 0 ] && ok || fail "no file: exit 0"
expect_line '^No field metrics recorded yet \(\.claude/state/metrics/runs\.jsonl\)' "no file: says so, path repo-relative"

{
  # feature-implement: 4 runs, active 1..4 min; one run BLOCKED, one PROBES_BLOCKED.
  skill a:1 myspec:feature-implement 60000 100 '{"DONE":2}' 1 '{}'
  skill a:2 myspec:feature-implement 120000 200 '{"BLOCKED":1}' 2 '{"reuse-audit":1}'
  skill a:3 myspec:feature-implement 180000 300 '{"PROBES_BLOCKED":1}' 0 '{}'
  skill a:4 myspec:feature-implement 240000 400 '{"NEEDS_CONTEXT":1}' 0 '{}'
  # A resumed session re-emitted a:4 with a later end: the later one wins.
  skill a:4 myspec:feature-implement 600000 999 '{}' 0 '{}' 2099-01-01T00:00:00.000Z
  # Outside the default 30-day range.
  skill b:1 myspec:feature-plan 5000 1 '{}' 0 '{}' "$OLD"
  skill c:1 myspec:feature-plan 30000 50 '{}' 0 '{}'
  session s1 1000 10 3 '{"isolation-undecided":2,"reuse-audit":1}'
  session s2 3000 30 0 '{"isolation-undecided":1}'
  session s0 9 9 9 '{"old-block":9}' "$OLD"
  echo 'not json {'
  printf '{"schema":1,"kind":"skill","id":"torn'
} > "$RUNS"

# ── 1. JSON summary ──
run --json
[ "$STATUS" -eq 0 ] && ok || fail "json: exit 0"
check '.unreadable == 2' "damaged lines counted, not fatal"
check '.sessions.count == 2 and .sessions.fix_rounds == 3' "sessions in range"
check '.skills | map(.skill) == ["myspec:feature-implement","myspec:feature-plan"]' "skills ordered by runs"
check '.skills[0].runs == 4' "a re-emitted window counts once"
check '.skills[0].active_ms == {"p50":120000,"p90":600000}' "active p50 and p90 (nearest rank), latest record per id"
check '.skills[0].tokens_out_p50 == 200 and .skills[0].tokens_in_p50 == 11' "token medians"
check '.skills[0].blocked_runs == 2 and .skills[0].blocked_rate == 0.5' "BLOCKED and PROBES_BLOCKED count as blocked; NEEDS_CONTEXT does not"
check '.skills[0].fix_rounds == 3 and .skills[0].hook_blocks == 1' "fix rounds and hook blocks summed"
check '.skills[1].runs == 1' "a record older than the range is excluded"
check '.hook_blocks == [{"name":"isolation-undecided","count":3},{"name":"reuse-audit","count":1}]' "top hook blocks from session records in range"
check '.recording == "on"' "recording state"

# ── 2. ranges ──
run --since=all --json
check '.skills[1].runs == 2 and .sessions.count == 3' "--since=all includes old records"
run --since=2019-12-31 --json
check '.sessions.count == 3' "--since takes an ISO date"
run --since=soon
[ "$STATUS" -eq 1 ] && ok || fail "bad --since: exit 1"

# ── 3. text ──
run
expect_line '^myspec field metrics, since [0-9-]+: 2 sessions, 5 skill runs \(\.claude/state/metrics/runs\.jsonl\)' "header"
expect_line '^\| myspec:feature-implement \| 4 \| 8k \| [0-9]+% \| 2m \| 10m \| 11 \| 200 \| 2/4 \| 3 \| 1 \|$' "per-skill row"
expect_line '^Hook blocks: isolation-undecided 3, reuse-audit 1$' "hook block line"
expect_line '^2 unreadable line\(s\) skipped\.$' "unreadable note"

# ── 4. opt-out is reported, data still shown ──
OUTPUT=$(cd "$REPO" && DO_NOT_TRACK=1 node "$SCRIPT" 2>&1)
expect_line '^Recording is off: DO_NOT_TRACK\.$' "opt-out is named"
expect_line '^\| myspec:feature-implement' "existing data still summarised"

# ── 5. --file ──
cp "$RUNS" "$ROOT/metrics-copy.jsonl"
run --file="$ROOT/metrics-copy.jsonl" --json
check '.skills[0].runs == 4' "--file reads another file"

# ── 6. where the tokens go: cost, share, and the worst ──
# rec <json fields>: one schema 2 record in range.
rec() { printf '{"schema":2,"start":"2026-01-01T00:00:00.000Z","end":"%s","active_ms":1000,"tokens":{"in":0,"out":0,"cache_read":0,"cache_write":0},%s}\n' "$NOW" "$1"; }
{
  rec '"kind":"session","id":"w1:session","session":"w1session","cost":1000,"hook_blocks":{"command":900,"PreToolUse":5,"guard-x.sh":2},"slow_checks":[{"check":"npm test","runs":4,"total_ms":3600000,"max_ms":1200000}],"largest_subagents":[{"agent":"general-purpose","id":"a1","peak":330000,"growth":300000},{"agent":"Explore","id":"a2","peak":90000,"growth":60000}],"waiting":{"turns":30,"cost":200}'
  rec '"kind":"session","id":"w2:session","session":"w2","cost":1000,"slow_checks":[{"check":"npm test","runs":1,"total_ms":600000,"max_ms":600000}],"waiting":{"turns":0,"cost":0}'
  rec '"kind":"skill","id":"w1:1","session":"w1session","trigger":"model","skill":"code-review","agents":["a1"],"cost":500'
  # Started by the run above, after its window ended: its cost is counted there.
  rec '"kind":"skill","id":"w1session:agent-a1:t","session":"w1session","trigger":"subagent","skill":"code-review","cost":400'
  rec '"kind":"skill","id":"w1:3","session":"w1session","trigger":"model","skill":"myspec:feature-plan","cost":1200'
  # The same run before and after the upgrade: the later end is not the better record.
  rec '"kind":"skill","id":"w1:3","session":"w1session","trigger":"model","skill":"myspec:feature-plan","cost":1200' | sed 's/"schema":2/"schema":1/;s/"end":"[^"]*"/"end":"2098-01-01T00:00:00.000Z"/;s/1200/99999/'
  # Recorded when a short skill's window ran on into the user's task.
  skill w1:4 code-review 9000000 999999 '{}' 0 '{}'
} > "$ROOT/worst.jsonl"
run --file="$ROOT/worst.jsonl" --json
check '.skills | map([.skill, .runs, .measured_runs, .cost, .cost_share]) == [["myspec:feature-plan",1,1,1200,0.6],["code-review",3,2,500,0.25]]' "cost and share, most costly first; a run inside a run and an old endless window do not count"
check '.skills[1].active_ms.p90 == 1000' "an old endless window is not in the medians"
run --file="$ROOT/worst.jsonl"
expect_line '^Hook blocks: guard-x\.sh 2, hooks the transcript did not name 905$' "unnamed blocks do not hide the named ones"
expect_line '^- slow check npm test: 5 slow run\(s\) in 2 session\(s\), 1h10m in all, slowest 20m$' "worst: slow checks added up over sessions"
expect_line '^- subagent general-purpose: grew to 330k tokens of context \(session w1sessio, agent a1\)$' "worst: the largest subagent"
if grep -q Explore <<<"$OUTPUT"; then fail "worst: a subagent under the threshold is not listed"; else ok; fi
expect_line '^- turns that only wait: 30, 10% of the cost$' "worst: waiting"
expect_line '^1 run\(s\) of short skills were recorded before' "old endless windows are named"

printf 'friction-stats: %d passed, %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
