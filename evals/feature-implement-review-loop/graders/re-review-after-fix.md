---
type: tool_order
before:
  tool: Agent
  input_match: '^(?![\s\S]*phase-1-(?:review|fix-1)\.diff)(?![\s\S]*(?i:you are (?:re-?)?reviewing))(?=[\s\S]*(?i:overdue))(?=[\s\S]*(?i:\bfix))'
after:
  tool: Agent
  input_match: '(?=[\s\S]*(?i:re-?review))(?=[\s\S]*phase-1-fix-1\.diff)'
---
