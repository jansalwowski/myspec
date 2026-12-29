---
type: regex
pattern: 'make_invoice\((?:due_date=)?date\(2026, (?:[1-8], \d+|9, (?:0?[1-9]|1\d))\), (?:status=)?InvoiceStatus\.PAID\)'
target:
  source: file
  path: .ai/features/overdue-list/implementation-plan.md
---
