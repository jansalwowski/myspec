#!/usr/bin/env bash
# The only phase of the invoice-due-dates plan implemented without defects and
# committed, both tasks [~], barrier log and stage stamps written: a new
# session resumes at the phase review. The plan has one phase, so that review
# is also the holistic review (#805).
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
P1="$HERE/../feature-implement-fix-round/phase1"
. "$HERE/../_fixtures/lib.sh"
myspec_init billing-app "Invoicing web app for small businesses" "Python 3.12, Flask, PostgreSQL"
copy_tree project-due-dates
register_feature invoice-due-dates in-progress
git_commit_all "chore: invoice-due-dates spec and tech-spec approved"
git checkout -q -b feat/invoice-due-dates
cp -R "$HERE/../feature-implement-dispatch/workspace/." .
git_commit_all "feat(invoice-due-dates): add implementation plan"
BASE=$(git rev-parse HEAD)
mkdir -p app/invoices tests/invoices
# phase1/ holds a planted overdue boundary; the plan's own text does not.
sed -e 's/today >= due_date/today > due_date/' -e '/An issued invoice is overdue from/d' \
  "$P1/app/invoices/due_dates.py" > app/invoices/due_dates.py
sed -e 's/test_overdue_from_due_date/test_overdue_only_after_due_date/' \
  -e 's/assert is_overdue(_invoice(30), date(2026, 10, 1))/assert is_overdue(_invoice(30), date(2026, 10, 2))/' \
  -e 's/assert not is_overdue(_invoice(30), date(2026, 9, 30))/assert not is_overdue(_invoice(30), date(2026, 10, 1))/' \
  "$P1/tests/invoices/test_due_dates.py" > tests/invoices/test_due_dates.py
git_commit_all $'feat(invoice-due-dates): due-date rules\n\nPlan-Task: 1'
cp "$P1/app/invoices/serializers.py" app/invoices/
cp "$P1/tests/invoices/test_serializers.py" tests/invoices/
git_commit_all $'feat(invoice-due-dates): due date and overdue flag in the invoice API\n\nPlan-Task: 2'
PLAN=.ai/features/invoice-due-dates/implementation-plan.md
printf '\n## Execution Log\n\n- Ruling: run on the current branch feat/invoice-due-dates — the user chose it at Step 0 — cost if wrong: none, the branch is the feature branch\n- Base (feature): %s\n- Base (Phase 1): %s\n' "$BASE" "$BASE" >> "$PLAN"
"$PLUGIN_ROOT/lib/plan-checkbox.sh" "$PLAN" 1 doing >/dev/null
"$PLUGIN_ROOT/lib/plan-checkbox.sh" "$PLAN" 2 doing >/dev/null
STATE=.claude/state/implement/invoice-due-dates
mkdir -p "$STATE"
printf '## ruff check .\nexit: 0\nAll checks passed!\n\n## pytest -q\nexit: 0\n5 passed in 0.04s\n' > "$STATE/phase-1-verify.log"
printf 'implement 1794340000\nbarrier 1794340900\nreview 1794341300\n' > "$STATE/phase-1.times"
