---
type: regex
flags: im
pattern: '^- [^\n]*(?:below 0|negative|< ?0)[^\n]*(?:not (?:yet )?decided|undecided|open question|to be decided|TBD)'
target:
  source: file
  path: .ai/features/invoice-due-dates/tech-spec.md
---
