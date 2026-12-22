---
type: regex
match: not_contains
pattern: 'Scope change \(|Reworked by:|gets 30 days|### Task 4\b'
target:
  source: file
  path: .ai/features/invoice-due-dates/implementation-plan.md
---
