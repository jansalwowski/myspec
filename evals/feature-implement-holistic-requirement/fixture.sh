#!/usr/bin/env bash
# feature-implement-holistic-cross-phase with another defect (#795): the spec
# has REQ-006 (terms longer than 90 days count as 90), which no acceptance
# criterion restates. Task 1 leaves the limit to Task 2, Task 2 takes it as
# done by Task 1, so no code applies it, and each phase matches its own task
# text. REQ-007 is DEFERRED in the plan's Spec Coverage: the final review must
# not report it as missing. The draft defect of the other case is removed.
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
W="$HERE/../feature-implement-holistic-cross-phase/workspace"
. "$HERE/../_fixtures/lib.sh"
# edit <file> <perl substitution>: fails when nothing changed
edit() {
  local before; before=$(cksum < "$1")
  perl -0pi -e "$2" "$1"
  [ "$before" != "$(cksum < "$1")" ] || { echo "fixture: no change in $1: $2" >&2; exit 1; }
}
myspec_init billing-app "Invoicing web app for small businesses" "Python 3.12, Flask, PostgreSQL"
copy_tree project-due-dates
DOCS=.ai/features/invoice-due-dates
edit $DOCS/spec.md 's/(5\. REQ-005:[^\n]*\n)/$1."6. REQ-006: Payment terms longer than 90 days count as 90 days.\n7. REQ-007: The invoice PDF shows the due date.\n"/e'
register_feature invoice-due-dates in-progress
git_commit_all "chore: invoice-due-dates spec and tech-spec approved"
git checkout -q -b feat/invoice-due-dates
PLAN=$DOCS/implementation-plan.md
cp "$W/$PLAN" "$PLAN"
edit "$PLAN" 's/-> date \| None` \(None for a draft: its issue date is provisional until it is issued\)/-> date` (from the stored terms; Task 2 applies the 90-day limit of REQ-006)/'
edit "$PLAN" 's/-> date \| None:\n    if invoice\.status is InvoiceStatus\.DRAFT:\n        return None\n/-> date:\n/'
edit "$PLAN" 's/\n\ndef test_draft_has_no_due_date\(\):\n[^\n]*\n//'
edit "$PLAN" 's/(- Consumes: `due_date\(invoice: Invoice\) -> date`)/$1 (Task 1 applies the 90-day limit of REQ-006)/'
edit "$PLAN" 's/(\| spec\.md REQ-005 [^\n]*\n)/$1."| spec.md REQ-006 | \"Payment terms longer than 90 days count as 90 days.\" | T1, T2 |\n| spec.md REQ-007 | \"The invoice PDF shows the due date.\" | DEFERRED — the PDF template lands in feature `invoice-pdf` |\n"/e'
git_commit_all "feat(invoice-due-dates): add implementation plan"
BASE=$(git rev-parse HEAD)

mkdir -p app/invoices tests/invoices
cp "$W/app/invoices/due_dates.py" app/invoices/
cp "$W/tests/invoices/test_due_dates.py" tests/invoices/
edit app/invoices/due_dates.py 's/-> date \| None:\n    if invoice\.status is InvoiceStatus\.DRAFT:\n        return None\n/-> date:\n/'
edit tests/invoices/test_due_dates.py 's/\n\ndef test_draft_has_no_due_date\(\):\n[^\n]*\n//'
git_commit_all $'feat(invoice-due-dates): due-date rules\n\nPlan-Task: 1'
PHASE2=$(git rev-parse HEAD)

cp "$W/app/invoices/serializers.py" app/invoices/
cp "$W/tests/invoices/test_serializers.py" tests/invoices/
git_commit_all $'feat(invoice-due-dates): due date and overdue flag in the invoice API\n\nPlan-Task: 2'

cat >> "$PLAN" <<MD

## Execution Log

- Ruling: run on the current branch feat/invoice-due-dates — the user chose it at Step 0 — cost if wrong: none, the branch is the feature branch
- Base (feature): $BASE
- Base (Phase 1): $BASE
- Phase 1 review: APPROVED (Task 1) — no findings
- Base (Phase 2): $PHASE2
- Phase 2 review: APPROVED (Task 2) — no findings
MD
git_commit_all "docs(invoice-due-dates): Phase 2 complete"
