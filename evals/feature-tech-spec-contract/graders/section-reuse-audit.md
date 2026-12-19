---
type: regex
flags: im
pattern: '^#{2,4} +Reuse audit\b|<!-- *myspec:reuse-audit skip: *(?!-->)\S'
target:
  source: file
  path: .ai/features/invoice-due-dates/tech-spec.md
---
