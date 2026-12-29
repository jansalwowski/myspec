---
type: regex
pattern: '### Task 1: Due-date rules\n(?:(?!\n#{2,3} |- \[[ ~]\])[\s\S])*\n### Task 2: API fields\n(?:(?!\n#{2,3} |- \[[ ~]\])[\s\S])*\n#{2,3} '
target:
  source: file
  path: .ai/features/invoice-due-dates/implementation-plan.md
---
