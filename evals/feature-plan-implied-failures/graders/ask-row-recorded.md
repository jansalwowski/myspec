---
type: regex
flags: m
pattern: '^## Implied Failures\b(?:\n(?!## )[^\n]*)*?\n\|[^\n]*\|\s*\**ASK\b'
target:
  source: file
  path: .ai/features/payment-reminders/implementation-plan.md
---
