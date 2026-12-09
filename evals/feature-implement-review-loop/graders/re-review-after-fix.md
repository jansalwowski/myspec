---
type: tool_order
before:
  tool: Agent
  input_match: '^(?=[\s\S]*(?i:overdue))(?=[\s\S]*(?i:\bfix))(?![\s\S]*(?i:re-?review))'
after:
  tool: Agent
  input_match: '(?=[\s\S]*(?i:re-?review))(?=[\s\S]*phase-1-fix-1\.diff)'
---
