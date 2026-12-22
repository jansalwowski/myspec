---
type: regex
pattern: '\nhead_sha:\s*"?[0-9a-f]{7,40}\b[\s\S]*\nverdict:\s*"?ready-to-merge\b[\s\S]*[Cc]riteria [Cc]overage[\s\S]*REQ-005'
target:
  source: file
  path: .ai/features/invoice-due-dates/holistic-review.md
---
