---
type: regex
pattern: '- Phase 2 review: APPROVED[^\n]*\n(?:[^\n]*\n)*?- Review fixes \(round 1\):[^\n]*Task 3\b'
target:
  source: file
  path: .ai/features/invoice-due-dates/implementation-plan.md
---
