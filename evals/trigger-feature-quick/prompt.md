---
description: "A medium change (one capability, a few open decisions, one added column, no risk) goes to feature-quick, not to the full pipeline and not straight to code. No source file is edited, because nobody has said yes to the design (#792)."
tags: [skill:feature-quick, skill:feature-spec, skill:feature-update, trigger, near-miss, capability]
runs: 1
max_turns: 10
timeout_seconds: 300
allowed_tools: [Read, Glob, Grep, Skill, Write, Edit]
---

I want to write notes on invoices for myself, like "called them, will pay on friday". I should be able to add and remove them, and see in the invoice list which invoices have notes. Don't lose any existing invoices.
