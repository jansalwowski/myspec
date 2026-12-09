---
type: regex
pattern: '^(?![\s\S]*[Rr]uling:[^\n]*[Pp]hases? \d+ and \d+ run concurrently)[\s\S]*## Execution Order'
target:
  source: file
  path: .ai/features/invoice-due-dates/implementation-plan.md
---
