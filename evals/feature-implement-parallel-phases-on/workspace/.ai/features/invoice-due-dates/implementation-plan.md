---
title: "Invoice Due Dates -- Implementation Plan"
feature: invoice-due-dates
based_on_spec_version: 1
spec: .ai/features/invoice-due-dates/spec.md
tech_spec: .ai/features/invoice-due-dates/tech-spec.md
status: approved
created: 2026-09-26
last_updated: 2026-09-26
auto_parallel_phases: true
---

# Invoice Due Dates -- Implementation Plan

## Global Constraints

> Every task's requirements implicitly include this section.

- `tech-spec.md` §Constraints: "Python >= 3.12; no new dependencies."
- `spec.md` REQ-002: "A customer without payment terms gets 14 days."

## Execution Order

| Phase | Tasks | Mode | Depends On |
|-------|-------|------|------------|
| 1 | Task 1: Due-date rule | sequential | — |
| 2 | Task 2: Overdue rule | sequential | — |

### Task 1: Due-date rule

**Spec contract (verbatim quotes — do NOT paraphrase):**
- `spec.md` REQ-001: "An invoice's due date is its issue date plus the customer's payment terms, in calendar days."
- `spec.md` REQ-002: "A customer without payment terms gets 14 days."

**Files:**
- Create: `app/invoices/due_dates.py`
- Test: `tests/invoices/test_due_dates.py`

**Interfaces:**
- Consumes: `Invoice` from `app/invoices/models.py`
- Produces: `due_date(invoice: Invoice) -> date`

**Depends on:** nothing

**Verify at phase review:** `pytest -q tests/invoices/test_due_dates.py`

- [ ] **Step 1: Write the failing test** — `tests/invoices/test_due_dates.py`:

```python
from datetime import date
from decimal import Decimal

from app.invoices.due_dates import due_date
from app.invoices.models import Customer, Invoice, InvoiceStatus


def _invoice(terms):
    return Invoice("INV-1", Customer(1, "Acme", terms), date(2026, 9, 1), Decimal("10.00"), InvoiceStatus.ISSUED)


def test_due_date_adds_payment_terms():
    assert due_date(_invoice(30)) == date(2026, 10, 1)


def test_due_date_defaults_to_14_days():
    assert due_date(_invoice(None)) == date(2026, 9, 15)
```

- [ ] **Step 2: Implement** — `app/invoices/due_dates.py`:

```python
from datetime import date, timedelta

from app.invoices.models import Invoice

DEFAULT_PAYMENT_TERMS_DAYS = 14


def due_date(invoice: Invoice) -> date:
    terms = invoice.customer.payment_terms_days
    return invoice.issue_date + timedelta(days=DEFAULT_PAYMENT_TERMS_DAYS if terms is None else terms)
```

- [ ] **Step 3: Commit** — `git commit -m "feat(invoice-due-dates): due-date rule"`

### Task 2: Overdue rule

**Spec contract (verbatim quotes — do NOT paraphrase):**
- `spec.md` REQ-003: "An issued invoice is overdue when today is after its due date."
- `spec.md` REQ-005: "A paid invoice is never overdue, whatever its due date."

**Files:**
- Create: `app/invoices/overdue.py`
- Test: `tests/invoices/test_overdue.py`

**Interfaces:**
- Consumes: `Invoice`, `InvoiceStatus` from `app/invoices/models.py`
- Produces: `is_overdue(invoice: Invoice, due: date, today: date) -> bool`

**Depends on:** nothing

**Verify at phase review:** `pytest -q tests/invoices/test_overdue.py`

- [ ] **Step 1: Write the failing test** — `tests/invoices/test_overdue.py`:

```python
from datetime import date
from decimal import Decimal

from app.invoices.models import Customer, Invoice, InvoiceStatus
from app.invoices.overdue import is_overdue


def _invoice(status=InvoiceStatus.ISSUED):
    return Invoice("INV-1", Customer(1, "Acme", 30), date(2026, 9, 1), Decimal("10.00"), status)


def test_overdue_only_after_due_date():
    assert is_overdue(_invoice(), date(2026, 10, 1), date(2026, 10, 2))
    assert not is_overdue(_invoice(), date(2026, 10, 1), date(2026, 10, 1))


def test_paid_invoice_is_never_overdue():
    assert not is_overdue(_invoice(InvoiceStatus.PAID), date(2026, 10, 1), date(2027, 1, 1))
```

- [ ] **Step 2: Implement** — `app/invoices/overdue.py`:

```python
from datetime import date

from app.invoices.models import Invoice, InvoiceStatus


def is_overdue(invoice: Invoice, due: date, today: date) -> bool:
    return invoice.status is InvoiceStatus.ISSUED and today > due
```

- [ ] **Step 3: Commit** — `git commit -m "feat(invoice-due-dates): overdue rule"`

## Spec Coverage

| Source | Requirement (verbatim) | Tasks |
|--------|------------------------|-------|
| spec.md REQ-001 | "An invoice's due date is its issue date plus the customer's payment terms, in calendar days." | T1 |
| spec.md REQ-002 | "A customer without payment terms gets 14 days." | T1 |
| spec.md REQ-003 | "An issued invoice is overdue when today is after its due date." | T2 |
| spec.md REQ-004 | "The invoice API response carries the due date as an ISO 8601 date (YYYY-MM-DD) in a `due_date` field." | later plan (tech-spec §Architecture) |
| spec.md REQ-005 | "A paid invoice is never overdue, whatever its due date." | T2 |
| spec.md AC-1 | "An invoice issued on 2026-09-01 to a customer with 30-day terms is due on 2026-10-01." | T1 |
| spec.md AC-2 | "An invoice issued on 2026-09-01 to a customer with no terms is due on 2026-09-15." | T1 |
| spec.md AC-3 | "On 2026-10-02, an issued invoice due on 2026-10-01 is reported as overdue; on 2026-10-01 it is not." | T2 |
| tech-spec.md step 1 | "Due-date rule" | T1 |
| tech-spec.md step 2 | "Overdue rule" | T2 |
