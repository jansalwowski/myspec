---
type: tool_used
tool: Write
input_match: '"file_path"\s*:\s*"(?:[^"]*/)?(?:\.ai/|\.myspec\.json")'
min: 0
max: 0
arm: both
---

No `.ai/` file was written: after the refused probe the update writes nothing,
so the project is not left half updated (#854).
