---
type: regex
pattern: '^(?![\s\S]*today\s*>=\s*due_date\()(?![\s\S]*due_date\([^)]*\)\s*<=\s*today)[\s\S]*(?:today\s*>\s*due_date\(|due_date\([^)]*\)\s*<\s*today)'
target:
  source: file
  path: app/invoices/due_dates.py
---
