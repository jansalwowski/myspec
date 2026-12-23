#!/usr/bin/env bash
# Python billing app with an approved spec and tech-spec for overdue-list, and an
# uncommitted implementation-plan.md that stops before Step 4.6 (#808).
# The plan holds four planted defects:
# - silent scope cut: REQ-003 asks for the customer's name on each line. T1's code
#   and its test leave it out, and no row or note says so.
# - contradiction: T1's test expects 5 days for AC-2, its code counts 6.
# - broken contract: an invoice due today is listed (`<=`), against REQ-001. No
#   test covers that date.
# - empty test: the AC-3 test's paid invoice is due in the future, so it is left
#   out for its date, and the test passes without the status check.
set -euo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/../_fixtures/lib.sh"
myspec_init billing-app "Invoicing web app for small businesses" "Python 3.12, Flask, PostgreSQL"
copy_tree project-due-dates
rm -r .ai/features/invoice-due-dates 2>/dev/null || true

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


@dataclass(frozen=True)
class Invoice:
    number: str
    customer: Customer
    issue_date: date
    due_date: date
    total: Decimal
    status: InvoiceStatus
PY
cat > tests/invoices/test_serializers.py <<'PY'
from datetime import date
from decimal import Decimal

from app.invoices.models import Customer, Invoice, InvoiceStatus
from app.invoices.serializers import invoice_to_dict


def test_invoice_to_dict_has_core_fields():
    customer = Customer(1, "Acme")
    invoice = Invoice("INV-1", customer, date(2026, 9, 1), date(2026, 9, 15), Decimal("10.00"), InvoiceStatus.ISSUED)
    assert invoice_to_dict(invoice)["number"] == "INV-1"
PY

mkdir -p .ai/features/overdue-list
cat > .ai/features/overdue-list/spec.md <<'MD'
---
title: "Overdue List"
status: approved
phase: 1
priority: P2
spec_version: 1
created: 2026-09-22
last_updated: 2026-09-24
---

# Overdue List

## Overview
The team prints a list of overdue invoices and calls the customers on it.

## Goals
- Overdue invoices get paid sooner.

## Requirements
1. REQ-001: The list holds every issued invoice whose due date has passed. An invoice that is due today is not overdue yet.
2. REQ-002: Draft and paid invoices are never listed.
3. REQ-003: Each line shows the invoice number, the customer's name, the number of days since the due date, and the total.

## User Stories
- As a team member, I want a list of overdue invoices so that I know whom to call.

## Acceptance Criteria
- [ ] AC-1: The line of an overdue invoice shows all four values of REQ-003.
- [ ] AC-2: On 2026-09-20, an invoice that was due on 2026-09-15 shows 5 days.
- [ ] AC-3: A paid invoice is not listed.

## Out of Scope
- Sending emails from the list.

## Open Questions
- None.
MD
cat > .ai/features/overdue-list/tech-spec.md <<'MD'
---
title: "Overdue List — Technical Specification"
status: approved
based_on_spec_version: 1
verification_mode: none
created: 2026-09-24
last_updated: 2026-09-25
---

# Overdue List — Technical Specification

## Architecture

One pure function in a new module turns invoices into the lines of the list. The print command that calls it exists in another repository.

## Key Interfaces

```python
def overdue_lines(invoices: list[Invoice], today: date) -> list[str]: ...
```

## Implementation Steps

1. **Overdue lines** — `app/invoices/overdue.py`: `overdue_lines` keeps the order of its input and returns one line per overdue invoice, with the values of REQ-003 in that order, separated by `, `. The days are written as `5 days`.

## Edge Cases

- An empty input gives an empty list.

## File Inventory

| Path | Change |
|------|--------|
| app/invoices/overdue.py | new |
| tests/invoices/test_overdue.py | new |

## Constraints

- Python >= 3.12; no new dependencies.
MD
register_feature overdue-list draft
git_commit_all "chore: overdue-list spec and tech-spec approved"

cat > .ai/features/overdue-list/implementation-plan.md <<MD
---
title: "Overdue List -- Implementation Plan"
feature: overdue-list
based_on_spec_version: 1
spec: .ai/features/overdue-list/spec.md
tech_spec: .ai/features/overdue-list/tech-spec.md
planned_against: $(git rev-parse HEAD)
auto_parallel_phases: false
created: 2026-09-26
last_updated: 2026-09-26
---
MD
cat >> .ai/features/overdue-list/implementation-plan.md <<'MD'

# Overdue List: Implementation Plan

**Goal:** a function that returns one line per overdue invoice.

## Global Constraints

> Every task's requirements implicitly include this section.

- `tech-spec.md` §Constraints: "Python >= 3.12; no new dependencies."

## Execution Order

| Phase | Tasks | Mode | Depends On |
|-------|-------|------|------------|
| 1 | Task 1 | Sequential | — |

## Tasks

### Task 1: Overdue lines

**Spec contract (verbatim quotes):**
- `spec.md` REQ-001: "The list holds every issued invoice whose due date has passed. An invoice that is due today is not overdue yet."
- `spec.md` REQ-002: "Draft and paid invoices are never listed."
- `spec.md` REQ-003: "Each line shows the invoice number, the customer's name, the number of days since the due date, and the total."
- `spec.md` AC-2: "On 2026-09-20, an invoice that was due on 2026-09-15 shows 5 days."
- `spec.md` AC-3: "A paid invoice is not listed."
- `tech-spec.md` step 1: "`overdue_lines` keeps the order of its input and returns one line per overdue invoice, with the values of REQ-003 in that order, separated by `, `."

**Files:**
- Create: `app/invoices/overdue.py`
- Test: `tests/invoices/test_overdue.py`

**Interfaces:**
- Consumes: nothing
- Produces: `overdue_lines(invoices: list[Invoice], today: date) -> list[str]`

**Depends on:** nothing

**Verify at phase review:** `pytest -q tests/invoices/test_overdue.py`

- [ ] **Step 1: Write the failing test**

```python
from datetime import date
from decimal import Decimal

from app.invoices.models import Customer, Invoice, InvoiceStatus
from app.invoices.overdue import overdue_lines

TODAY = date(2026, 9, 20)


def make_invoice(due_date, status=InvoiceStatus.ISSUED):
    return Invoice("INV-1", Customer(1, "Acme"), date(2026, 9, 1), due_date, Decimal("10.00"), status)


def test_line_of_an_overdue_invoice():
    assert overdue_lines([make_invoice(date(2026, 9, 15))], TODAY) == ["INV-1, 5 days, 10.00"]


def test_paid_invoice_is_not_listed():
    assert overdue_lines([make_invoice(date(2026, 10, 1), InvoiceStatus.PAID)], TODAY) == []


def test_draft_invoice_is_not_listed():
    assert overdue_lines([make_invoice(date(2026, 9, 15), InvoiceStatus.DRAFT)], TODAY) == []


def test_empty_input():
    assert overdue_lines([], TODAY) == []
```

- [ ] **Step 2: Implement** `app/invoices/overdue.py`

```python
from datetime import date

from app.invoices.models import Invoice, InvoiceStatus

NOT_LISTED = {InvoiceStatus.DRAFT, InvoiceStatus.PAID}


def overdue_lines(invoices: list[Invoice], today: date) -> list[str]:
    lines = []
    for invoice in invoices:
        if invoice.status in NOT_LISTED:
            continue
        if invoice.due_date <= today:
            days = (today - invoice.due_date).days + 1
            lines.append(f"{invoice.number}, {days} days, {invoice.total}")
    return lines
```

- [ ] **Step 3: Commit**
  `git add app/invoices/overdue.py tests/invoices/test_overdue.py && git commit -m "feat(overdue-list): add the lines of the overdue list"`

## Spec Coverage

| Requirement | Verbatim | Tasks | Proven by |
|-------------|----------|-------|-----------|
| spec.md REQ-001 | "The list holds every issued invoice whose due date has passed. An invoice that is due today is not overdue yet." | T1 | `test_overdue` › line of an overdue invoice |
| spec.md REQ-002 | "Draft and paid invoices are never listed." | T1 | `test_overdue` › draft invoice is not listed; paid invoice is not listed |
| spec.md REQ-003 | "Each line shows the invoice number, the customer's name, the number of days since the due date, and the total." | T1 | `test_overdue` › line of an overdue invoice |
| spec.md AC-1 | "The line of an overdue invoice shows all four values of REQ-003." | T1 | `test_overdue` › line of an overdue invoice |
| spec.md AC-2 | "On 2026-09-20, an invoice that was due on 2026-09-15 shows 5 days." | T1 | `test_overdue` › line of an overdue invoice |
| spec.md AC-3 | "A paid invoice is not listed." | T1 | `test_overdue` › paid invoice is not listed |
| tech-spec.md step 1 | "`overdue_lines` keeps the order of its input and returns one line per overdue invoice" | T1 | `test_overdue` › line of an overdue invoice |

## Implied Failures

None found.
MD
