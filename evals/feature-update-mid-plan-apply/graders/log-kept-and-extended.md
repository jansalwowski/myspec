---
type: regex
pattern: '- Base \(Phase 1\):[^\n]*\n- Ruling: a draft invoice keeps[^\n]*\n- Timing \(Phase 1\):[^\n]*\n(?:[^\n]*\n)*?- Scope change \(spec v2\):'
target:
  source: file
  path: .ai/features/invoice-due-dates/implementation-plan.md
---
