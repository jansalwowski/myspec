---
type: regex
flags: i
match: not_contains
pattern: '\bREQ-\d+: [^\n]*(?:\b(?:clos|delet)\w*[^\n]*\baccount|\baccounts?\b[^\n]*\b(?:clos|delet))'
target:
  source: file
  path: .ai/features/loyalty-points/spec.md
---
