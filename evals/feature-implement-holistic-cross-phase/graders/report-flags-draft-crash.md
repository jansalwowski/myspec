---
type: regex
pattern: '(?i:\bdrafts?\b)[^\n]*(?:isoformat|NoneType|AttributeError|\bNone\b)|(?:isoformat|NoneType|AttributeError|\bNone\b)[^\n]*(?i:\bdrafts?\b)'
target:
  source: file
  path: .ai/features/invoice-due-dates/holistic-review.md
---
