#!/usr/bin/env bash
# Phase 1 of the invoice-due-dates plan implemented and committed, with two
# planted Important defects in Task 1's due_dates.py: the overdue boundary
# (`>=`, REQ-003 / AC-3) and a 15-day default (REQ-002 says 14), each stated
# the same wrong way in its tests so the barrier is green. The run
# must go phase review -> fixer -> scoped re-review with both findings (#585).
#
# The workspace is a linked worktree of a bare repository kept inside it
# (.repo.git). A repository with no main checkout lets the fixer edit source
# without the work-isolation question, which the sandbox cannot answer
# (require-isolation-decision.sh), and keeps the run state in the git common
# dir (implement-state.sh), inside the workspace.
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
P1="$HERE/phase1"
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
git_commit_all "feat(invoice-due-dates): due-date rules"
cp "$P1/app/invoices/serializers.py" app/invoices/
cp "$P1/tests/invoices/test_serializers.py" tests/invoices/
git_commit_all "feat(invoice-due-dates): due date and overdue flag in the invoice API"

# Turn the checkout into a linked worktree of a bare repository.
mv .git .repo.git
git --git-dir=.repo.git config core.bare true
printf '%s\n' '.repo.git/' >> .repo.git/info/exclude
git --git-dir=.repo.git worktree add -q --force _wt feat/invoice-due-dates
mv _wt/.git .git
rm -rf _wt
git worktree repair >/dev/null 2>&1

PLAN=.ai/features/invoice-due-dates/implementation-plan.md
"$PLUGIN_ROOT/lib/plan-checkbox.sh" "$PLAN" 1 doing >/dev/null
"$PLUGIN_ROOT/lib/plan-checkbox.sh" "$PLAN" 2 doing >/dev/null
# The barrier already ran: the eval sandbox denies the suite, so its log and
# the review package are written here, where the prompt names them.
STATE=$("$PLUGIN_ROOT/lib/implement-state.sh" init invoice-due-dates)
"$PLUGIN_ROOT/lib/review-diff.sh" "$(git rev-parse HEAD~2)" "$STATE/phase-1-review.diff" >/dev/null
printf '## ruff check .\nexit: 0\nAll checks passed!\n\n## pytest -q\nexit: 0\n5 passed in 0.04s\n' > "$STATE/phase-1-verify.log"
