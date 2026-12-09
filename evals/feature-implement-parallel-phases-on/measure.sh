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
ARM="${1:-}" RUNS="${2:-}" OUT="${3:-}"
case "$ARM:$RUNS" in
  on:[1-9]*|off:[1-9]*) [ -n "$OUT" ] && [ -z "${RUNS//[0-9]/}" ] || ARM="" ;;
  *) ARM="" ;;
esac
[ -n "$ARM" ] || { echo "usage: measure.sh <on|off> <runs> <out-dir>" >&2; exit 2; }
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "$HERE/../.." && pwd)"
CASE_DIR="$REPO/evals/feature-implement-parallel-phases-$ARM"
mkdir -p "$OUT"
OUT="$(cd "$OUT" && pwd -P)"
# A fresh snapshot per call, so a rerun into the same directory measures the current tree.
SNAP="$OUT/plugin"
rm -rf "$SNAP"
mkdir -p "$SNAP"
git -C "$REPO" ls-files -z --cached --others --exclude-standard \
  | (cd "$REPO" && while IFS= read -r -d '' f; do { [ -e "$f" ] || [ -L "$f" ]; } && printf '%s\0' "$f"; done) \
  | (cd "$REPO" && tar --null -T - -cf -) | (cd "$SNAP" && tar -xf -)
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
  # The same conditions as the case graders (graders/*.md).
  D="$W/app/invoices/due_dates.py" O="$W/app/invoices/overdue.py"
  due=0; grep -Eq 'DEFAULT_PAYMENT_TERMS_DAYS *(: *[A-Za-z_]+ *)?= *14([^0-9]|$)' "$D" 2>/dev/null && grep -q 'def due_date(' "$D" && due=1
  ovd=0; grep -Eq 'today *> *due([^A-Za-z_]|$)|due *< *today' "$O" 2>/dev/null && ! grep -Eq 'today *>= *due|due *<= *today' "$O" && grep -q 'def is_overdue(' "$O" && ovd=1
  done_=0; grep -q -- '- \[x\]' "$P" && ! grep -Eq -- '- \[[ ~]\]' "$P" && done_=1
  rul=0; grep -Eq '[Rr]uling:.*[Pp]hases? 1 and 2 run concurrently' "$P" && rul=1
  # Worktrees asked for (distinct slugs in task-worktree.sh create commands) and merged.
  wt=$(grep -oE 'task-worktree\.sh\\" create [A-Za-z0-9._-]+' "$TR" | sort -u | wc -l | tr -d ' ')
  mrg=$(grep -o 'task-worktree: merged [^ ,]*' "$TR" | sort -u | wc -l | tr -d ' ')
  blk=$(grep -o 'Status:\*\* BLOCKED\|Status: BLOCKED' "$TR" | wc -l | tr -d ' ')
  printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$ARM" "$i" "$WALL" "${COST:-?}" "${TURNS:-?}" "$due" "$ovd" "$done_" "$rul" "$wt" "$mrg" "$blk"
done
