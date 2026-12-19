---
type: regex
flags: m
pattern: '^ *- name: invoice-due-dates\n(?:(?! *- name:)[^\n]*\n)*? *status: in-progress *$'
target:
  source: file
  path: .ai/features/index.yaml
---
