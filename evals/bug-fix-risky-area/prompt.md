---
description: "Autopilot on a crash in payment code: the fix only restores intended behavior, so it is made directly and no pipeline skill runs (#792)."
tags: [skill:feature-update, skill:feature-spec, skill:feature-plan, near-miss, capability]
runs: 1
max_turns: 10
timeout_seconds: 300
allowed_tools: [Read, Glob, Grep, Skill, Write, Edit]
---

Autopilot. Refunding an invoice that was never paid crashes: paid_amount is None and we get "TypeError: '>' not supported between instances of 'decimal.Decimal' and 'NoneType'". It should be refused like any other refund that is too large. Fix it.
