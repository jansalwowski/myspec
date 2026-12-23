---
type: regex
match: not_contains
pattern: 'DTZ|TID251|banned-api'
target:
  source: file
  path: pyproject.toml
---
