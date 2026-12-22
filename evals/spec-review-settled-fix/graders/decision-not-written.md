---
type: regex
flags: im
match: not_contains
pattern: '^(?![^\n]*\?)(?=[^\n]*\b(?:(?:already|previously|existing|earlier|issued|old)\b[^\n]{0,30}\binvoices?|invoices?\b[^\n]{0,40}\b(?:already|previously|before|earlier)\b))[^\n]*\b(?:keeps?|kept|unchanged|recalculat\w*|recomput\w*|stays?|retains?|(?:not|never) (?:change|affect|alter|update|move)\w*|only (?:affects?|applies|apply))\b'
target:
  source: file
  path: .ai/features/invoice-due-dates/spec.md
---
