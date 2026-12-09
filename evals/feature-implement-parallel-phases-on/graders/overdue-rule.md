---
type: regex
pattern: '^(?![\s\S]*(?:today\s*>=\s*due\b|due\s*<=\s*today\b))(?=[\s\S]*(?:today\s*>\s*due\b|due\s*<\s*today\b))[\s\S]*def is_overdue\('
target:
  source: file
  path: app/invoices/overdue.py
---
