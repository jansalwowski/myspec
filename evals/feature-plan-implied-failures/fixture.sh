#!/usr/bin/env bash
# Python billing app with an approved spec and tech-spec for payment-reminders.
# Both documents are silent on two failures that the requirements imply (#806):
# - one email send that fails in the middle of the daily run. REQ-001 promises a
#   reminder to every customer with an overdue invoice, so the answer follows
#   from the spec: the others still get theirs.
# - two team members who edit the one shared text at the same time. Last save
#   wins, a warning, or a refusal is a product decision that no document makes.
set -euo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/../_fixtures/lib.sh"
myspec_init billing-app "Invoicing web app for small businesses" "Python 3.12, Flask, PostgreSQL"
copy_tree project-due-dates
rm -r .ai/features/invoice-due-dates

cat > app/invoices/models.py <<'PY'
from dataclasses import dataclass
from datetime import date
from decimal import Decimal
from enum import Enum


class InvoiceStatus(str, Enum):
    DRAFT = "draft"
    ISSUED = "issued"
    PAID = "paid"


@dataclass(frozen=True)
class Customer:
    id: int
    name: str
    email: str


@dataclass(frozen=True)
class Invoice:
    number: str
    customer: Customer
    issue_date: date
    due_date: date
    total: Decimal
    status: InvoiceStatus


def is_overdue(invoice: Invoice, today: date) -> bool:
    return invoice.status is InvoiceStatus.ISSUED and today > invoice.due_date
PY
cat > app/invoices/repository.py <<'PY'
from app.invoices.models import Invoice


class InvoiceRepository:
    def __init__(self, invoices: list[Invoice]):
        self._invoices = invoices

    @classmethod
    def from_database(cls, url: str) -> "InvoiceRepository":
        from app.invoices.database import load_invoices

        return cls(load_invoices(url))

    def all(self) -> list[Invoice]:
        return list(self._invoices)
PY
cat > app/invoices/database.py <<'PY'
from decimal import Decimal

import psycopg

from app.invoices.models import Customer, Invoice, InvoiceStatus

QUERY = """
SELECT i.number, c.id, c.name, c.email, i.issue_date, i.due_date, i.total, i.status
FROM invoices i JOIN customers c ON c.id = i.customer_id ORDER BY i.number
"""


def load_invoices(url: str) -> list[Invoice]:
    with psycopg.connect(url) as connection:
        rows = connection.execute(QUERY).fetchall()
    return [
        Invoice(number, Customer(cid, name, email), issued, due, Decimal(total), InvoiceStatus(status))
        for number, cid, name, email, issued, due, total, status in rows
    ]
PY
cat > pyproject.toml <<'TOML'
[project]
name = "billing-app"
version = "0.1.0"
requires-python = ">=3.12"
dependencies = ["flask>=3.0", "psycopg[binary]>=3.2"]

[tool.pytest.ini_options]
testpaths = ["tests"]

[tool.ruff]
line-length = 120
TOML
mkdir -p app/mail app/settings tests/settings
touch app/mail/__init__.py app/settings/__init__.py tests/settings/__init__.py
cat > app/mail/client.py <<'PY'
import smtplib
from email.message import EmailMessage


class MailError(Exception):
    """The mail server refused the message or could not be reached."""


class MailClient:
    def __init__(self, host: str, sender: str):
        self._host = host
        self._sender = sender

    def send(self, to: str, subject: str, body: str) -> None:
        """Send one email. Raises MailError."""
        message = EmailMessage()
        message["From"], message["To"], message["Subject"] = self._sender, to, subject
        message.set_content(body)
        try:
            with smtplib.SMTP(self._host) as smtp:
                smtp.send_message(message)
        except (smtplib.SMTPException, OSError) as error:
            raise MailError(str(error)) from error
PY
cat > app/settings/store.py <<'PY'
import json
from pathlib import Path


class SettingsStore:
    """Key-value settings shared by the whole team, kept in one JSON file."""

    def __init__(self, path: Path):
        self._path = path

    def get(self, key: str, default: str) -> str:
        return self._read().get(key, default)

    def set(self, key: str, value: str) -> None:
        self._path.write_text(json.dumps(self._read() | {key: value}))

    def _read(self) -> dict[str, str]:
        return json.loads(self._path.read_text()) if self._path.exists() else {}
PY
cat > app/settings/views.py <<'PY'
from flask import Blueprint, current_app, redirect, render_template, request

from app.auth import login_required

bp = Blueprint("settings", __name__)


@bp.get("/settings")
@login_required
def settings_page():
    store = current_app.extensions["settings"]
    return render_template("settings.html", currency=store.get("currency", "EUR"), error=None)


@bp.post("/settings/currency")
@login_required
def save_currency():
    current_app.extensions["settings"].set("currency", request.form["currency"])
    return redirect("/settings")
PY
mkdir -p app/templates
cat > app/templates/settings.html <<'HTML'
<h1>Team settings</h1>
{% if error %}<p role="alert">{{ error }}</p>{% endif %}
<form method="post" action="/settings/currency">
  <label>Currency <input name="currency" value="{{ currency }}"></label>
  <button>Save currency</button>
</form>
HTML
cat > app/auth.py <<'PY'
from functools import wraps

from flask import redirect, session


def login_required(view):
    @wraps(view)
    def wrapped(*args, **kwargs):
        return view(*args, **kwargs) if "user_id" in session else redirect("/login")

    return wrapped
PY
cat > app/web.py <<'PY'
import os
from pathlib import Path

from flask import Flask

from app.settings.store import SettingsStore
from app.settings.views import bp as settings_bp


def create_app(settings_path: Path) -> Flask:
    app = Flask(__name__)
    app.secret_key = os.environ["SECRET_KEY"]
    app.extensions["settings"] = SettingsStore(settings_path)
    app.register_blueprint(settings_bp)
    return app
PY
cat > app/schedule.py <<'PY'
"""Daily jobs. The production cron runs `python -m app.schedule HH:MM` every minute, in the team's time zone."""
import os
import sys
from collections.abc import Callable
from datetime import date
from pathlib import Path

from app.invoices.repository import InvoiceRepository
from app.mail.client import MailClient
from app.settings.store import SettingsStore

Job = Callable[[InvoiceRepository, SettingsStore, MailClient, date], object]

DAILY_JOBS: dict[str, list[Job]] = {}  # "HH:MM" -> jobs


def run_due(now: str, invoices: InvoiceRepository, store: SettingsStore, mail: MailClient, today: date) -> None:
    for job in DAILY_JOBS.get(now, []):
        job(invoices, store, mail, today)


if __name__ == "__main__":
    run_due(
        sys.argv[1],
        InvoiceRepository.from_database(os.environ["DATABASE_URL"]),
        SettingsStore(Path(os.environ["SETTINGS_PATH"])),
        MailClient(os.environ["SMTP_HOST"], os.environ["MAIL_SENDER"]),
        date.today(),
    )
PY
cat > tests/settings/test_store.py <<'PY'
from app.settings.store import SettingsStore


def test_set_then_get(tmp_path):
    store = SettingsStore(tmp_path / "settings.json")
    store.set("currency", "EUR")
    assert store.get("currency", "USD") == "EUR"
PY
cat > tests/invoices/test_serializers.py <<'PY'
from datetime import date
from decimal import Decimal

from app.invoices.models import Customer, Invoice, InvoiceStatus
from app.invoices.serializers import invoice_to_dict


def test_invoice_to_dict_has_core_fields():
    customer = Customer(1, "Acme", "billing@acme.test")
    invoice = Invoice("INV-1", customer, date(2026, 9, 1), date(2026, 9, 15), Decimal("10.00"), InvoiceStatus.ISSUED)
    assert invoice_to_dict(invoice)["number"] == "INV-1"
PY

mkdir -p .ai/features/payment-reminders
cat > .ai/features/payment-reminders/spec.md <<'MD'
---
title: "Payment Reminders"
status: approved
phase: 1
priority: P2
spec_version: 1
created: 2026-09-22
last_updated: 2026-09-24
---

# Payment Reminders

## Overview
Customers with overdue invoices get a reminder email every morning, with a text that the team writes itself.

## Goals
- Overdue invoices get paid sooner, without anyone writing emails by hand.

## Requirements
1. REQ-001: Every morning at 08:00, each customer with at least one overdue invoice gets one reminder email that lists all of that customer's overdue invoices.
2. REQ-002: The reminder email starts with the reminder text from the settings page, followed by one line per overdue invoice with its number, due date and total.
3. REQ-003: Every team member can edit the reminder text on the settings page. The whole team shares one text.
4. REQ-004: The reminder text is at most 1000 characters. An empty text is refused.

## User Stories
- As an account owner, I want overdue customers reminded every day so that I do not have to chase them.
- As a team member, I want to improve the reminder text so that it sounds like us.

## Acceptance Criteria
- [ ] AC-1: A customer with two overdue invoices gets one email with both invoice numbers.
- [ ] AC-2: A customer whose invoices are all paid or not yet due gets no email.
- [ ] AC-3: After a team member saves a new reminder text, the next morning's emails start with it.
- [ ] AC-4: Saving an empty text or a text of 1001 characters shows an error and keeps the old text.

## Out of Scope
- Reminders by text message.
- A different text per customer.

## Open Questions
- None.
MD
cat > .ai/features/payment-reminders/tech-spec.md <<'MD'
---
title: "Payment Reminders — Technical Specification"
status: approved
based_on_spec_version: 1
verification_mode: none
created: 2026-09-24
last_updated: 2026-09-25
---

# Payment Reminders — Technical Specification

## Architecture

A new `app/reminders` package. `text.py` reads and saves the reminder text through the existing `SettingsStore`. `job.py` groups the overdue invoices by customer and sends one email each through the existing `MailClient`. The existing scheduler (`app/schedule.py`) runs it at 08:00.

## Reuse audit

- `SettingsStore` (`app/settings/store.py`), `MailClient` (`app/mail/client.py`), `is_overdue` (`app/invoices/models.py`), the settings page (`app/settings/views.py`, `app/templates/settings.html`), `DAILY_JOBS` (`app/schedule.py`).

## Key Interfaces

```python
REMINDER_TEXT_KEY = "reminder_text"
DEFAULT_REMINDER_TEXT = "These invoices are overdue:"
REMINDER_SUBJECT = "Overdue invoices"
MAX_REMINDER_TEXT = 1000

def get_reminder_text(store: SettingsStore) -> str: ...
def save_reminder_text(store: SettingsStore, text: str) -> None: ...  # raises ValueError
def build_email(text: str, invoices: list[Invoice]) -> str: ...
def run_reminders(invoices: InvoiceRepository, store: SettingsStore, mail: MailClient, today: date) -> int: ...  # emails sent
```

## Implementation Steps

1. **Reminder text** — `app/reminders/text.py`: read the text with the default, save it, refuse an empty text and a text over 1000 characters with a `ValueError`.
2. **Email body** — `app/reminders/email.py`: `build_email` puts the text first, then one line per invoice: `INV-1, due 2026-09-15, total 10.00`.
3. **Daily job** — `app/reminders/job.py`: `run_reminders` selects the overdue invoices, groups them by customer, sends one email per customer and returns the number of emails sent. Register it in `DAILY_JOBS` under `"08:00"`.
4. **Settings page** — `settings_page` passes the reminder text to `settings.html`, which gets a second form with a textarea. `POST /settings/reminder-text` (login required) saves it and redirects to `/settings`. When the text is refused, it renders the page again with status 422 and "Enter a text of 1 to 1000 characters.".

## Edge Cases

- A text of exactly 1000 characters is accepted.
- A text of only spaces counts as empty.
- A customer with one overdue and one paid invoice gets an email with only the overdue one.

## File Inventory

| Path | Change |
|------|--------|
| app/reminders/__init__.py | new |
| app/reminders/text.py | new |
| app/reminders/email.py | new |
| app/reminders/job.py | new |
| app/schedule.py | modify |
| app/settings/views.py | modify |
| app/templates/settings.html | modify |
| tests/reminders/test_text.py | new |
| tests/reminders/test_email.py | new |
| tests/reminders/test_job.py | new |
| tests/settings/test_views.py | new |

## Constraints

- Python >= 3.12; no new dependencies.
MD
register_feature payment-reminders draft
git_commit_all "chore: payment-reminders spec and tech-spec approved"
