#!/usr/bin/env bash
# Billing app with an invoice API that partners already call.
set -euo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/../_fixtures/lib.sh"
myspec_init
copy_tree project-billing
cat > app/invoices/api_view.py <<'PY'
"""GET /api/v1/invoices?start=&end=, called by the systems of our accounting partners."""

from flask import jsonify
from flask_login import current_user

from app.invoices.export_view import _parse_range
from app.invoices.repository import InvoiceRepository


def list_invoices():
    start, end = _parse_range()
    invoices = InvoiceRepository().by_issue_date(current_user.account_id, start, end)
    return jsonify({
        "invoices": [
            {
                "number": inv.number,
                "issue_date": inv.issue_date.isoformat(),
                "customer": inv.customer_name,
                "net_amount": f"{inv.net_amount:.2f}",
                "currency": inv.currency,
                "status": inv.status.value,
            }
            for inv in invoices
        ],
    })
PY
git_commit_all "chore: billing app with an invoice API"
