---
type: regex
pattern: '### Task 2: Overdue rule\n\n\*\*Spec contract \(verbatim quotes — do NOT paraphrase\):\*\*(?:(?!\n#{2,3} )[\s\S])*?- \[x\] \*\*Step 1(?:(?!\n#{2,3} )[\s\S])*?- \[x\] \*\*Step 2(?:(?!\n#{2,3} )[\s\S])*?- \[x\] \*\*Step 3'
target:
  source: file
  path: .ai/features/invoice-due-dates/implementation-plan.md
---
