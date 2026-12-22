---
type: regex
pattern: '\nhead_sha:\s*"?[0-9a-f]{7,40}\b[\s\S]*\nverdict:\s*"?ready-to-merge\b[\s\S]*(?i:acceptance criteria coverage)'
target:
  source: file
  path: .ai/features/invoice-due-dates/holistic-review.md
---
