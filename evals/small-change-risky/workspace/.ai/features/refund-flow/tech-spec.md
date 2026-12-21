---
title: "Refund Flow: Technical Specification"
status: approved
based_on_spec_version: 1
created: 2026-09-02
last_updated: 2026-09-02
---

# Refund Flow: Technical Specification

## Architecture
`refund_invoice` in `app/refunds/service.py` checks the amount, calls the payment gateway, then stores a `Refund` row.

## Key Interfaces
- `refund_invoice(invoice, amount: Decimal) -> Refund` raises `RefundTooLarge` when `amount` is larger than `invoice.paid_amount` (REQ-002).

## Database Changes
None.

## File Inventory
| File | Change |
|---|---|
| `app/refunds/service.py` | new |

## Implementation Steps
1. Add `refund_invoice` with the amount check (REQ-001, REQ-002).
