---
type: regex
flags: m
pattern: '^(?<![\s\S])-{3}\n(?=(?:(?!^-{3}$)[\s\S])*?^status: *draft[ \t]*$)(?=(?:(?!^-{3}$)[\s\S])*?^based_on_spec_version: *"?1"?[ \t]*$)'
target:
  source: file
  path: .ai/features/invoice-due-dates/tech-spec.md
---
