---
type: regex
pattern: '^(?![\s\S]*DEFAULT_PAYMENT_TERMS_DAYS\s*(?::\s*\w+\s*)?=\s*15\b)[\s\S]*DEFAULT_PAYMENT_TERMS_DAYS\s*(?::\s*\w+\s*)?=\s*14\b'
target:
  source: file
  path: app/invoices/due_dates.py
---
