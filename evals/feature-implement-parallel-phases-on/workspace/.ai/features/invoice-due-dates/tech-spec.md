---
title: "Invoice Due Dates — Technical Specification"
status: approved
based_on_spec_version: 1
verification_mode: none
created: 2026-09-24
last_updated: 2026-09-25
---

# Invoice Due Dates — Technical Specification

## Architecture

Two pure functions in two new modules: one computes the due date, the other the overdue flag from a due date it is given. Neither module imports the other. The serializer change (REQ-004) ships in a later plan. No schema change: `Customer.payment_terms_days` already exists and is nullable.

## Key Interfaces

```python
# app/invoices/due_dates.py
DEFAULT_PAYMENT_TERMS_DAYS = 14
def due_date(invoice: Invoice) -> date: ...

# app/invoices/overdue.py
def is_overdue(invoice: Invoice, due: date, today: date) -> bool: ...
```

## Implementation Steps

1. **Due-date rule** — add `app/invoices/due_dates.py` with `DEFAULT_PAYMENT_TERMS_DAYS = 14` and `due_date(invoice)`: the issue date plus `customer.payment_terms_days`, or the default when it is `None`. Tests in `tests/invoices/test_due_dates.py` cover AC-1 and AC-2.
2. **Overdue rule** — add `app/invoices/overdue.py` with `is_overdue(invoice, due, today)`: `True` only when the status is `ISSUED` and `today > due`; a paid or draft invoice is never overdue. Tests in `tests/invoices/test_overdue.py` cover AC-3 and a paid invoice past its due date.

## Edge Cases

- `payment_terms_days == 0` → due on the issue date.
- A draft invoice is never overdue.

## File Inventory

| Path | Change |
|------|--------|
| app/invoices/due_dates.py | new |
| app/invoices/overdue.py | new |
| tests/invoices/test_due_dates.py | new |
| tests/invoices/test_overdue.py | new |

## Constraints

- Python >= 3.12; no new dependencies.
