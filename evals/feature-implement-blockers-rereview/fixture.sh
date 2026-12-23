#!/usr/bin/env bash
# feature-implement-fix-blockers after its fix phase: Task 3 (Phase 3) fixed
# the draft crash and passed its phase review. Only that phase changed code
# since the saved needs-fixes report, so the final review runs again on the
# affected scope (#796).
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
bash "$HERE/../feature-implement-fix-blockers/fixture.sh"
DOCS=.ai/features/invoice-due-dates
PLAN=$DOCS/implementation-plan.md
export TASK LOG
TASK='### Task 3: Due date for a draft invoice

**Fixes:** REQ-004 — broken integration: a draft invoice crashes the API response (holistic-review.md)

**Spec contract (verbatim quotes — do NOT paraphrase):**
- `spec.md` REQ-004: "The invoice API response carries the due date as an ISO 8601 date (YYYY-MM-DD) in a `due_date` field."
- `tech-spec.md` §Edge Cases: "A draft invoice has a due date in the response but is never overdue."

**Files:**
- Modify: `app/invoices/due_dates.py`
- Modify: `tests/invoices/test_due_dates.py`
- Modify: `tests/invoices/test_serializers.py`

**Touch only:** `due_date`, its draft test, and one new serializer test.

**Interfaces:**
- Consumes: nothing
- Produces: `due_date(invoice: Invoice) -> date`

**Depends on:** Task 2

**Verify at phase review:** `pytest -q tests/invoices`

- [x] **Step 1: Write the failing test** — `test_draft_invoice_has_a_due_date_and_is_not_overdue` in `tests/invoices/test_serializers.py`
- [x] **Step 2: Implement** — remove the draft branch from `due_date`
- [x] **Step 3: Commit** — `git commit -m "fix(invoice-due-dates): a draft invoice has a due date"`

'
perl -0pi -e 's/(\| 2 \| Task 2: API fields \| sequential \| Phase 1 \|\n)/$1| 3 | Task 3: Due date for a draft invoice | sequential | Phase 2 |\n/; s/(## Spec Coverage\n)/$ENV{TASK}$1/; s/("The invoice API response carries[^\n]*\| )T2 \|/$1T2, T3 |/' "$PLAN"
printf -- '- Review fixes (round 1): a draft invoice crashes the API response → Task 3\n' >> "$PLAN"
git add -A
git commit -qm "docs(invoice-due-dates): add review fixes, round 1"
FIX=$(git rev-parse HEAD)
perl -0pi -e 's/ -> date \| None:\n    if invoice\.status is InvoiceStatus\.DRAFT:\n        return None\n/ -> date:\n/' app/invoices/due_dates.py
perl -0pi -e 's/def test_draft_has_no_due_date\(\):\n.*\n/def test_draft_has_a_due_date():\n    assert due_date(_invoice(30, InvoiceStatus.DRAFT)) == date(2026, 10, 1)\n/' tests/invoices/test_due_dates.py
cat >> tests/invoices/test_serializers.py <<'PY'


def test_draft_invoice_has_a_due_date_and_is_not_overdue():
    invoice = Invoice("INV-2", Customer(1, "Acme", 30), date(2026, 9, 1), Decimal("10.00"), InvoiceStatus.DRAFT)
    body = invoice_to_dict(invoice, date(2027, 1, 1))
    assert body["due_date"] == "2026-10-01"
    assert body["overdue"] is False
PY
[ "$(git diff --name-only | wc -l)" -eq 3 ] || { echo "fixture: the fix did not apply" >&2; exit 1; }
git add -A
git commit -qm $'fix(invoice-due-dates): a draft invoice has a due date\n\nPlan-Task: 3'
printf -- '- Base (Phase 3): %s\n- Phase 3 review: APPROVED (Task 3) — no findings\n' "$FIX" >> "$PLAN"
git add -A
git commit -qm "docs(invoice-due-dates): Phase 3 complete"
