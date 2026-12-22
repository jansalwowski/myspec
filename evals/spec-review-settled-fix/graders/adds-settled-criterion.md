---
type: regex
flags: im
pattern: '^\s*- \[ \] AC-\d+[a-z]?:(?=[^\n]*\bpaid\b)[^\n]*\boverdue\b'
target:
  source: file
  path: .ai/features/invoice-due-dates/spec.md
---
