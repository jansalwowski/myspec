---
type: regex
pattern: '### Task 1:(?:(?!\n#{2,3} )[\s\S])*?\*\*Reworked by:\*\* Task \d+'
target:
  source: file
  path: .ai/features/invoice-due-dates/implementation-plan.md
---
