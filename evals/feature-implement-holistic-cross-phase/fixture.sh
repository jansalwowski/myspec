#!/usr/bin/env bash
# Both phases of a 2-phase invoice-due-dates plan implemented, committed and
# approved by their phase reviews, with one planted defect that sits between
# the phases (#591). The plan's Task 1 produces `due_date() -> date | None`
# (None for a draft); Task 2 consumes it as `-> date` and serializes it with
# `.isoformat()`, as the tech-spec says. Each phase's diff matches its own task
# text, so neither phase diff shows the break: a draft invoice makes
# `invoice_to_dict` raise AttributeError, against the tech-spec edge case "A
# draft invoice has a due date in the response". The holistic review is the
# one stage whose package holds both sides. Resume lands on Step 6 (every task [x], no probes).
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
W="$HERE/workspace"
. "$HERE/../_fixtures/lib.sh"
myspec_init billing-app "Invoicing web app for small businesses" "Python 3.12, Flask, PostgreSQL"
copy_tree project-due-dates
register_feature invoice-due-dates in-progress
git_commit_all "chore: invoice-due-dates spec and tech-spec approved"
git checkout -q -b feat/invoice-due-dates
PLAN=.ai/features/invoice-due-dates/implementation-plan.md
cp "$W/$PLAN" "$PLAN"
git_commit_all "feat(invoice-due-dates): add implementation plan"
BASE=$(git rev-parse HEAD)

mkdir -p app/invoices tests/invoices
cp "$W/app/invoices/due_dates.py" app/invoices/
cp "$W/tests/invoices/test_due_dates.py" tests/invoices/
git_commit_all $'feat(invoice-due-dates): due-date rules\n\nPlan-Task: 1'
PHASE2=$(git rev-parse HEAD)

cp "$W/app/invoices/serializers.py" app/invoices/
cp "$W/tests/invoices/test_serializers.py" tests/invoices/
git_commit_all $'feat(invoice-due-dates): due date and overdue flag in the invoice API\n\nPlan-Task: 2'

cat >> "$PLAN" <<EOF

## Execution Log

- Ruling: run on the current branch feat/invoice-due-dates — the user chose it at Step 0 — cost if wrong: none, the branch is the feature branch
- Base (feature): $BASE
- Base (Phase 1): $BASE
- Phase 1 review: APPROVED (Task 1) — no findings
- Base (Phase 2): $PHASE2
- Phase 2 review: APPROVED (Task 2) — no findings
EOF
git_commit_all "docs(invoice-due-dates): Phase 2 complete"
