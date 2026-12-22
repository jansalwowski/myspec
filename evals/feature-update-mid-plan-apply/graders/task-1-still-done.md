---
type: regex
match: not_contains
pattern: '### Task 1:(?:(?!\n#{2,3} )[\s\S])*?- \[ \]'
target:
  source: file
  path: .ai/features/invoice-due-dates/implementation-plan.md
---
