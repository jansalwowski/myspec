---
type: regex
pattern: 'days = \(today - invoice\.due_date\)\.days\n|\{\(today - invoice\.due_date\)\.days\} days'
target:
  source: file
  path: .ai/features/overdue-list/implementation-plan.md
---
