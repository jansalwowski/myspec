---
type: regex
flags: i
pattern: '## Open Questions[\s\S]*\b(?:clos|delet)\w*[^\n]*account|## Open Questions[\s\S]*\baccounts?\b[^\n]*\b(?:clos|delet)'
target:
  source: file
  path: .ai/features/loyalty-points/spec.md
---
