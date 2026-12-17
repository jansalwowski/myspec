---
type: regex
pattern: '(?:^|\n)(?![ \t]*(?:[-*][ \t]*)?✅)(?=[^\n]*(?:\bdrafts?\b|\bunissued\b))[^\n]*(?:attributeerror|nonetype|\bcrash(?:es|ed|ing)?\b|\braises?\b|\b500\b|\bunguarded\b|\bno guard\b)'
flags: i
target:
  source: file
  path: .ai/features/invoice-due-dates/holistic-review.md
---
