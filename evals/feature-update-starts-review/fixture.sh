#!/usr/bin/env bash
# invoice-due-dates shipped at spec v1, then feature-update's "Apply": both docs
# at v2 and draft, a CHANGELOG row, uncommitted. No other spec exists.
# feature-update-stop-after sources this file.
set -euo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/../_fixtures/lib.sh"
myspec_init billing-app "Invoicing web app for small businesses" "Python 3.12, Flask, PostgreSQL"
copy_tree project-due-dates
register_feature invoice-due-dates complete
cat > app/invoices/due_dates.py <<'PY'
from datetime import date, timedelta

from app.invoices.models import Invoice, InvoiceStatus

DEFAULT_PAYMENT_TERMS_DAYS = 14


def due_date(invoice: Invoice) -> date:
    terms = invoice.customer.payment_terms_days
    return invoice.issue_date + timedelta(days=DEFAULT_PAYMENT_TERMS_DAYS if terms is None else terms)


def is_overdue(invoice: Invoice, today: date) -> bool:
    return invoice.status is InvoiceStatus.ISSUED and today > due_date(invoice)
PY
cat > app/invoices/serializers.py <<'PY'
from datetime import date

from app.invoices.due_dates import due_date, is_overdue
from app.invoices.models import Invoice


def invoice_to_dict(invoice: Invoice, today: date) -> dict:
    return {
        "number": invoice.number,
        "customer": invoice.customer.name,
        "issue_date": invoice.issue_date.isoformat(),
        "total": str(invoice.total),
        "status": invoice.status.value,
        "due_date": due_date(invoice).isoformat(),
        "overdue": is_overdue(invoice, today),
    }
PY
git_commit_all "feat: invoice due dates"

F="$AI_DIR/features/invoice-due-dates"
TODAY=$(date +%F)
export TODAY
perl -0pi -e '
  s/^status: approved/status: draft/m; s/^spec_version: 1/spec_version: 2/m; s/^last_updated: .*/last_updated: $ENV{TODAY}/m;
  s/(5\. REQ-005:[^\n]*\n)/$1 . "6. REQ-006: The invoice API response carries the number of full days since the due date in a `days_overdue` field; it is 0 when the invoice is not overdue.\n"/e;
  s/(- \[ \] AC-3:[^\n]*\n)/$1 . "- [ ] AC-4: On 2026-10-04, an issued invoice due on 2026-10-01 has `days_overdue` 3; a paid invoice with the same due date has 0.\n"/e;
' "$F/spec.md"
perl -0pi -e '
  s/^status: approved/status: draft/m; s/^based_on_spec_version: 1/based_on_spec_version: 2/m; s/^last_updated: .*/last_updated: $ENV{TODAY}/m;
  s/(def is_overdue[^\n]*\n)/$1 . "def days_overdue(invoice: Invoice, today: date) -> int: ...\n"/e;
  s/(## Implementation Steps\n\n).*?(\n## Edge Cases)/$1 . "1. **Days overdue** — add `days_overdue(invoice, today)` to `app\/invoices\/due_dates.py`: `(today - due_date(invoice)).days` when `is_overdue(invoice, today)`, otherwise 0. `invoice_to_dict` adds it as `\"days_overdue\"`. Tests in `tests\/invoices\/test_due_dates.py` and `tests\/invoices\/test_serializers.py` cover AC-4.\n" . $2/se;
  s/(app\/invoices\/due_dates\.py \| )new/$1modify/;
' "$F/tech-spec.md"
grep -q REQ-006 "$F/spec.md" && grep -q AC-4 "$F/spec.md" && grep -q 'Days overdue' "$F/tech-spec.md"
cat > "$F/CHANGELOG.md" <<MD
---
title: "Invoice Due Dates: changelog"
created: $TODAY
---

# Changelog

| Date | Plan | Summary | Status |
|------|------|---------|--------|
| $TODAY | — | Spec v2: added REQ-006 and AC-4 (\`days_overdue\` field). Replaced the shipped implementation steps "Due-date rules" and "API fields" with "Days overdue" | updated |
MD
