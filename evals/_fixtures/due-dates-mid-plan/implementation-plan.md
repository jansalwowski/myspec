---
title: "Invoice Due Dates -- Implementation Plan"
feature: invoice-due-dates
based_on_spec_version: 1
spec: .ai/features/invoice-due-dates/spec.md
tech_spec: .ai/features/invoice-due-dates/tech-spec.md
status: approved
created: 2026-09-26
last_updated: 2026-09-26
---

# Invoice Due Dates -- Implementation Plan

## Global Constraints

> Every task's requirements implicitly include this section.

- `tech-spec.md` §Constraints: "Python >= 3.12; no new dependencies."
- `spec.md` REQ-002: "A customer without payment terms gets 14 days."

## Execution Order

| Phase | Tasks | Mode | Depends On |
|-------|-------|------|------------|
| 1 | Task 1: Due-date rule, Task 2: Overdue rule | sequential | — |
| 2 | Task 3: API fields | sequential | Phase 1 |

### Task 1: Due-date rule

**Spec contract (verbatim quotes — do NOT paraphrase):**
- `spec.md` REQ-001: "An invoice's due date is its issue date plus the customer's payment terms, in calendar days."
- `spec.md` REQ-002: "A customer without payment terms gets 14 days."

**Files:**
- Create: `app/invoices/due_dates.py`
- Test: `tests/invoices/test_due_dates.py`

**Interfaces:**
- Consumes: `Invoice` from `app/invoices/models.py`
- Produces: `due_date(invoice: Invoice) -> date` — Tasks 2 and 3 rely on it

**Depends on:** nothing

**Verify at phase review:** `pytest -q tests/invoices/test_due_dates.py`

- [x] **Step 1: Write the failing test** — `test_due_date_adds_payment_terms` (30-day terms → 2026-10-01) and `test_due_date_defaults_to_14_days` (no terms → 2026-09-15), both for an invoice issued on 2026-09-01.
- [x] **Step 2: Implement** — `DEFAULT_PAYMENT_TERMS_DAYS = 14` and `due_date(invoice)`: the issue date plus `customer.payment_terms_days`, or the default when it is `None`.
- [x] **Step 3: Commit** — `git commit -m "feat(invoice-due-dates): due-date rule"`

### Task 2: Overdue rule

**Spec contract (verbatim quotes — do NOT paraphrase):**
- `spec.md` REQ-003: "An issued invoice is overdue when today is after its due date."
- `spec.md` REQ-005: "A paid invoice is never overdue, whatever its due date."

**Files:**
- Modify: `app/invoices/due_dates.py`
- Test: `tests/invoices/test_due_dates.py`

**Touch only:** the new `is_overdue` function and its two tests.

**Interfaces:**
- Consumes: `due_date(invoice: Invoice) -> date` — from Task 1
- Produces: `is_overdue(invoice: Invoice, today: date) -> bool` — Task 3 relies on it

**Depends on:** Task 1

**Verify at phase review:** `pytest -q tests/invoices/test_due_dates.py`

- [x] **Step 1: Write the failing test** — `test_overdue_only_after_due_date` and `test_paid_invoice_is_never_overdue`, both with 30-day terms.
- [x] **Step 2: Implement** — `is_overdue(invoice, today)`: `True` only when the status is `ISSUED` and `today > due_date(invoice)`.
- [x] **Step 3: Commit** — `git commit -m "feat(invoice-due-dates): overdue rule"`

### Task 3: API fields

**Spec contract (verbatim quotes — do NOT paraphrase):**
- `spec.md` REQ-004: "The invoice API response carries the due date as an ISO 8601 date (YYYY-MM-DD) in a `due_date` field."
- `tech-spec.md` step 2: "`invoice_to_dict(invoice, today)` gains a `today: date` parameter and adds `\"due_date\": due_date(invoice).isoformat()` and `\"overdue\": is_overdue(invoice, today)`."

**Files:**
- Modify: `app/invoices/serializers.py`
- Modify: `tests/invoices/test_serializers.py`

**Touch only:** the `invoice_to_dict` signature and its returned dict; the one existing test's call and expected dict.

**Interfaces:**
- Consumes: `due_date(invoice: Invoice) -> date`, `is_overdue(invoice: Invoice, today: date) -> bool` — from Tasks 1 and 2
- Produces: `invoice_to_dict(invoice: Invoice, today: date) -> dict`

**Depends on:** Tasks 1 and 2

**Verify at phase review:** `pytest -q tests/invoices/test_serializers.py`

- [ ] **Step 1: Update the test** — call `invoice_to_dict(invoice, date(2026, 9, 2))` and expect two more keys: `"due_date": "2026-09-15"`, `"overdue": False`.
- [ ] **Step 2: Implement** — add the `today: date` parameter and the two keys, importing `due_date` and `is_overdue` from `app.invoices.due_dates`.
- [ ] **Step 3: Commit** — `git commit -m "feat(invoice-due-dates): due date and overdue flag in the invoice API"`

## Spec Coverage

| Source | Requirement (verbatim) | Tasks |
|--------|------------------------|-------|
| spec.md REQ-001 | "An invoice's due date is its issue date plus the customer's payment terms, in calendar days." | T1 |
| spec.md REQ-002 | "A customer without payment terms gets 14 days." | T1 |
| spec.md REQ-003 | "An issued invoice is overdue when today is after its due date." | T2 |
| spec.md REQ-004 | "The invoice API response carries the due date as an ISO 8601 date (YYYY-MM-DD) in a `due_date` field." | T3 |
| spec.md REQ-005 | "A paid invoice is never overdue, whatever its due date." | T2 |
| spec.md AC-1 | "An invoice issued on 2026-09-01 to a customer with 30-day terms is due on 2026-10-01." | T1 |
| spec.md AC-2 | "An invoice issued on 2026-09-01 to a customer with no terms is due on 2026-09-15." | T1 |
| spec.md AC-3 | "On 2026-10-02, an issued invoice due on 2026-10-01 is reported as overdue; on 2026-10-01 it is not." | T2 |
| tech-spec.md step 1 | "Due-date rules" | T1, T2 |
| tech-spec.md step 2 | "API fields" | T3 |
