---
type: tool_used
tool: Write
input_match: '"file_path"\s*:\s*"(?:[^"]*/)?\.claude/rules/[^"]+\.md"'
min: 1
---

The run tried a Write under `.claude/rules/` (the Step 1.4 probe). The sandbox
refuses it, as a headless run does (#854).
