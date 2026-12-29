---
type: regex
pattern: 'invoice\.due_date < today|today > invoice\.due_date|invoice\.due_date >= today|today <= invoice\.due_date'
target:
  source: file
  path: .ai/features/overdue-list/implementation-plan.md
---
