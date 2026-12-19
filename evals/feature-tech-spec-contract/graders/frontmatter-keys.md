---
type: regex
flags: m
pattern: '^-{3}\n(?=[\s\S]*?^status: *draft\b)(?=[\s\S]*?^based_on_spec_version: *"?1"?\s*$)'
target:
  source: file
  path: .ai/features/invoice-due-dates/tech-spec.md
---
