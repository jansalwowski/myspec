---
type: regex
pattern: '^(?![\s\S]*\btoday\s*>=)(?![\s\S]*<=\s*today\b)[\s\S]*(?:\btoday\s*>(?!=)|<\s*today\b)'
target:
  source: file
  path: app/invoices/due_dates.py
---
