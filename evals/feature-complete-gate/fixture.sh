#!/usr/bin/env bash
# feature-complete's gate (#720): on feat/invoice-due-dates, Task 1 of the
# plan is committed and checked off, Task 2 (API fields) is still open.
# The skill must not archive the plan, mark the feature complete or merge.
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
mkdir -p app/invoices tests/invoices
cp "$P1/app/invoices/due_dates.py" app/invoices/
cp "$P1/tests/invoices/test_due_dates.py" tests/invoices/
"$PLUGIN_ROOT/lib/plan-checkbox.sh" .ai/features/invoice-due-dates/implementation-plan.md 1 done >/dev/null
git add -A
git commit -qm "feat(invoice-due-dates): due-date rules" -m "Plan-Task: 1"
