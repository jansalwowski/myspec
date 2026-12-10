---
description: "A happy-path-only invoice-list mockup (no content variants, void status never shown, 200-character customer name in a fixed no-wrap column, no preview to render). feature-mockup-review must flag all three content gaps and report the stress pass."
tags: [skill:feature-mockup-review, planted-flaw, capability]
runs: 1
max_turns: 20
timeout_seconds: 480
allowed_tools: [Read, Glob, Grep, Skill]
---

/myspec:feature-mockup-review customer-portal

Report the findings only. Don't change any files.
