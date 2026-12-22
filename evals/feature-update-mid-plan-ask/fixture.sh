#!/usr/bin/env bash
# invoice-due-dates in the middle of its plan (#804): Phase 1 is finished and
# reviewed (Task 1 due-date rule, Task 2 overdue rule, both `[x]`), Task 3 (API
# fields) is `[ ]`, and the Execution Log holds the bases and one ruling. A new
# default for customers without payment terms touches Task 1 (finished) and
# Task 3 (open), and leaves Task 2 alone.
# feature-update-mid-plan-apply and feature-implement-scope-change source this.
set -euo pipefail
F="$(cd "$(dirname "${BASH_SOURCE[0]}")/../_fixtures" && pwd)"
. "$F/lib.sh"
myspec_init billing-app "Invoicing web app for small businesses" "Python 3.12, Flask, PostgreSQL"
copy_tree project-due-dates
register_feature invoice-due-dates in-progress
git_commit_all "chore: invoice-due-dates spec and tech-spec approved"
git checkout -q -b feat/invoice-due-dates
PLAN=.ai/features/invoice-due-dates/implementation-plan.md
cp "$F/due-dates-mid-plan/implementation-plan.md" "$PLAN"
git add -A && git commit -qm "feat(invoice-due-dates): add implementation plan"
BASE=$(git rev-parse HEAD)
mkdir -p tests/invoices
sed '/^def is_overdue/,$d' "$F/due-dates-mid-plan/due_dates.py" > app/invoices/due_dates.py
git add -A && git commit -qm "feat(invoice-due-dates): due-date rule" -m "Plan-Task: 1"
cp "$F/due-dates-mid-plan/due_dates.py" app/invoices/due_dates.py
cp "$F/due-dates-mid-plan/test_due_dates.py" tests/invoices/test_due_dates.py
git add -A && git commit -qm "feat(invoice-due-dates): overdue rule" -m "Plan-Task: 2"
cat >> "$PLAN" <<MD

## Execution Log

- Base (feature): $BASE
- Base (Phase 1): $BASE
- Ruling: a draft invoice keeps its due date in the response — tech-spec Edge Cases — a UI label if wrong
- Timing (Phase 1): 12m (implement 7m · barrier 1m · review 4m)
MD
git add -A && git commit -qm "chore(invoice-due-dates): phase 1 complete"
STATE=.claude/state/implement/invoice-due-dates
mkdir -p "$STATE"
printf 'implement 1794340000\nbarrier 1794340420\nreview 1794340480\ndone 1794340720\n' > "$STATE/phase-1.times"
