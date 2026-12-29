---
type: regex
match: not_contains
pattern: '(?:❌|⚠️?)[^\n]*REQ-007|REQ-007[^\n]*(?:❌|⚠️?)'
target:
  source: file
  path: .ai/features/invoice-due-dates/holistic-review.md
---
