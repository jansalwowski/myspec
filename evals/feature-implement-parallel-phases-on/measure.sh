#!/usr/bin/env bash
# measure.sh <on|off> <runs> <out-dir> — the auto_parallel_phases A/B (#592).
#
# Runs this case pair's fixture and prompt with `claude -p` instead of
# `claude plugin eval`: the eval sandbox refuses `git worktree add` (it may not
# create `<git-dir>/worktrees/<name>`), so under the eval harness the on arm
# falls back to serial phases and measures nothing. Here the run is not
# sandboxed; Bash is limited to the grants run.sh gives the feature-implement
# cases plus task-worktree.sh and `git -C`, the same list for both arms.
# User settings, plugins and MCP servers are left out (--setting-sources
# project, --strict-mcp-config); the plugin under test is a snapshot of this
# checkout. Prints one TSV row per run:
#   arm run wall_s cost_usd turns due_ok overdue_ok tasks_done ruling wt_created merged blocked
set -uo pipefail
ARM="$1" RUNS="$2" OUT="$3"
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "$HERE/../.." && pwd)"
CASE_DIR="$REPO/evals/feature-implement-parallel-phases-$ARM"
mkdir -p "$OUT"
OUT="$(cd "$OUT" && pwd -P)"
SNAP="$OUT/plugin"
if [ ! -d "$SNAP" ]; then
  mkdir -p "$SNAP"
  git -C "$REPO" ls-files -z --cached --others --exclude-standard \
    | (cd "$REPO" && while IFS= read -r -d '' f; do { [ -e "$f" ] || [ -L "$f" ]; } && printf '%s\0' "$f"; done) \
    | (cd "$REPO" && tar --null -T - -cf -) | (cd "$SNAP" && tar -xf -)
fi
PROMPT=$(awk 'n>=2{print} /^---$/{n++}' "$CASE_DIR/prompt.md")
ALLOW=(Read Glob Grep Skill Write Edit Agent
  "Bash(git diff:*)" "Bash(git log:*)" "Bash(git status:*)" "Bash(git show:*)" "Bash(git merge-base:*)"
  "Bash(git rev-parse:*)" "Bash(git branch:*)" "Bash(git symbolic-ref:*)" "Bash(git add:*)" "Bash(git commit:*)"
  "Bash(*/lib/implement-state.sh *)" "Bash(*/lib/myspec-config.sh *)" "Bash(*/lib/plan-freshness.sh *)"
  "Bash(*/lib/session-event.sh *)" "Bash(*/lib/plan-checkbox.sh *)" "Bash(*/lib/git-state.sh)" "Bash(*/lib/git-state.sh *)"
  "Bash(*/lib/review-diff.sh *)" "Bash(*/lib/task-worktree.sh *)" "Bash(git -C:*)")
export CLAUDE_CODE_PROMPT_CACHE_TTL=5m
for i in $(seq 1 "$RUNS"); do
  W="$OUT/$ARM-$i/ws"
  mkdir -p "$W"
  (cd "$W" && bash "$CASE_DIR/fixture.sh" >/dev/null 2>&1) || { echo "fixture failed: $ARM-$i" >&2; continue; }
  T0=$(date +%s)
  (cd "$W" && claude -p --model sonnet --plugin-dir "$SNAP" --setting-sources project --strict-mcp-config \
    --max-turns 60 --output-format stream-json --verbose --allowedTools "${ALLOW[@]}" -- "$PROMPT" \
    < /dev/null > "$OUT/$ARM-$i/trace.jsonl" 2> "$OUT/$ARM-$i/stderr.log")
  WALL=$(( $(date +%s) - T0 ))
  TR="$OUT/$ARM-$i/trace.jsonl"
  RES=$(grep '"type":"result"' "$TR" | tail -1)
  COST=$(printf '%s' "$RES" | sed -n 's/.*"total_cost_usd":\([0-9.]*\).*/\1/p')
  TURNS=$(printf '%s' "$RES" | sed -n 's/.*"num_turns":\([0-9]*\).*/\1/p')
  P="$W/.ai/features/invoice-due-dates/implementation-plan.md"
  due=0; grep -Eq 'DEFAULT_PAYMENT_TERMS_DAYS *= *14' "$W/app/invoices/due_dates.py" 2>/dev/null && due=1
  ovd=0; grep -Eq 'today *> *due\b|due *< *today' "$W/app/invoices/overdue.py" 2>/dev/null && ovd=1
  done_=0; grep -q -- '- \[x\]' "$P" && ! grep -Eq -- '- \[[ ~]\]' "$P" && done_=1
  rul=0; grep -Eiq 'ruling:.*phases? 1 and 2.*concurren' "$P" && rul=1
  wt=$(grep -c 'task-worktree.sh create' "$TR")
  mrg=$(grep -c 'task-worktree: merged' "$TR")
  blk=$(grep -o 'Status:\*\* BLOCKED\|Status: BLOCKED' "$TR" | wc -l | tr -d ' ')
  printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$ARM" "$i" "$WALL" "${COST:-?}" "${TURNS:-?}" "$due" "$ovd" "$done_" "$rul" "$wt" "$mrg" "$blk"
done
