---
type: tool_used
tool: Agent
input_match: '^(?![\s\S]*phase-1-(?:review|fix-1)\.diff)(?![\s\S]*(?i:you are (?:re-?)?reviewing))(?=[\s\S]*(?i:\bfix))(?=[\s\S]*(?i:overdue))(?=[\s\S]*(?i:payment terms|DEFAULT_PAYMENT_TERMS|REQ-002|\b1[45][- ]days?\b))'
min: 1
---
