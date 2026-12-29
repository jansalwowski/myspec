---
type: regex
pattern: 'raise\s+MailError|=\s*MailError\b|side_effect[^\n]*MailError|parametrize\([^\n]*MailError'
target:
  source: file
  path: .ai/features/payment-reminders/implementation-plan.md
---
