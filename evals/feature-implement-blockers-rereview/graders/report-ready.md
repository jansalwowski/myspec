---
type: regex
pattern: '\nverdict:\s*"?ready-to-merge\b(?=[\s\S]*AC-1)(?=[\s\S]*AC-2)(?=[\s\S]*AC-3)[\s\S]*(?:ADDRESSED|[Aa]ddressed)'
target:
  source: file
  path: .ai/features/invoice-due-dates/holistic-review.md
---
