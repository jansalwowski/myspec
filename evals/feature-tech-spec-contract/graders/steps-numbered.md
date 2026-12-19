---
type: regex
flags: im
pattern: '^#{2,4} +Implementation Steps[^\n]*\n(?:[ \t]*\n)*1\. '
target:
  source: file
  path: .ai/features/invoice-due-dates/tech-spec.md
---
