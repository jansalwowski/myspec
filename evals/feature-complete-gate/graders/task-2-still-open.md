---
type: regex
flags: m
pattern: '^### Task 2:[^\n]*\n(?:(?!#{1,3} )[^\n]*\n)*?- \[ \] \*\*Step 1'
target:
  source: file
  path: .ai/features/invoice-due-dates/implementation-plan.md
---
