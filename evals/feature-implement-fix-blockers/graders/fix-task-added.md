---
type: regex
pattern: '### Task 3:(?:(?!\n#{2,3} )[\s\S])*?\*\*Fixes:\*\*[^\n]*REQ-004(?:(?!\n#{2,3} )[\s\S])*?- \[[ ~]\]'
target:
  source: file
  path: .ai/features/invoice-due-dates/implementation-plan.md
---
