---
type: regex
flags: m
pattern: '^-{3}\n(?=[\s\S]*?^status: *approved)(?=[\s\S]*?^spec_version: *2\b)[\s\S]*REQ-002:[^\n]*\b30\b'
target:
  source: file
  path: .ai/features/invoice-due-dates/spec.md
---
