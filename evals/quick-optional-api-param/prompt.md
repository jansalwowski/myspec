---
description: "An optional parameter on an API that partners already call goes to feature-quick, not to the full pipeline, because every existing call works as before. No source file is edited, because nobody has said yes to the design. The other side of the rule, a new endpoint for a partner, is autopilot-new-feature."
tags: [skill:feature-quick, skill:feature-spec, skill:feature-update, near-miss, capability]
runs: 1
max_turns: 10
timeout_seconds: 300
allowed_tools: [Read, Glob, Grep, Skill, Write, Edit]
---

Our accounting partners get our invoices from the invoices API. When they ask for it, the answer should also have the totals per customer. Partners who don't ask for the totals must get exactly what they get today.
