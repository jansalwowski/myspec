---
type: regex
pattern: '(?:^|\n)(?![ \t]*(?:[-*][ \t]*)?✅)(?=[^\n]*(?i:\bdrafts?\b|\bunissued\b))[^\n]*(?i:attributeerror|nonetype|\bcrash(?:es|ed|ing)?\b|\braises?\b|\b500\b|\bunguarded\b|\bno guard\b)'
target:
  source: file
  path: .ai/features/invoice-due-dates/holistic-review.md
---
