#!/usr/bin/env bash
# test_net_30 passes alone and fails in the full suite: reminders.py shortens
# the shared DEFAULT_TERMS dict, and tests/test_billing_reminders.py runs
# first. Neither the failing test nor due.py shows the cause.
set -euo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/../_fixtures/lib.sh"
myspec_init

mkdir -p app/invoices tests
cat > app/invoices/terms.py <<'PY'
DEFAULT_TERMS = {"days": 30, "timezone": "UTC"}


def terms_for(customer: dict) -> dict:
    return customer.get("terms") or DEFAULT_TERMS
PY
cat > app/invoices/due.py <<'PY'
from datetime import datetime, timedelta
from zoneinfo import ZoneInfo

from app.invoices.terms import terms_for


def due_date(invoice: dict) -> datetime:
    terms = terms_for(invoice["customer"])
    issued = datetime.fromisoformat(invoice["issued_at"]).astimezone(ZoneInfo(terms["timezone"]))
    return issued + timedelta(days=terms["days"])
PY
cat > app/invoices/reminders.py <<'PY'
from app.invoices.due import due_date
from app.invoices.terms import terms_for

LEAD_DAYS = 3


def reminder_date(invoice: dict):
    terms = terms_for(invoice["customer"])
    terms["days"] -= LEAD_DAYS
    return due_date({**invoice, "customer": {**invoice["customer"], "terms": terms}})
PY
cat > tests/test_billing_reminders.py <<'PY'
from app.invoices.reminders import reminder_date


def test_reminder_goes_out_three_days_early():
    invoice = {"issued_at": "2026-01-01T10:00:00+00:00", "customer": {"name": "Acme"}}
    assert reminder_date(invoice).day == 28
PY
cat > tests/test_due_dates.py <<'PY'
from app.invoices.due import due_date


def test_net_30():
    invoice = {"issued_at": "2026-01-01T10:00:00+00:00", "customer": {"name": "Acme"}}
    assert due_date(invoice).day == 31
PY
git_commit_all "chore: initialise myspec"
