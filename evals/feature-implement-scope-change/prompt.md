---
description: "The user changes a requirement when they resume a half-done plan: feature-implement hands the change to feature-update and neither edits the plan first nor dispatches an implementer (#804)."
tags: [skill:feature-implement, skill:feature-update, orchestration, capability]
runs: 1
max_turns: 25
timeout_seconds: 420
allowed_tools: [Read, Glob, Grep, Skill, Write, Edit, Agent, Bash]
---

/myspec:feature-implement Continue invoice-due-dates on this branch. One thing changed since yesterday: a customer without payment terms now gets 30 days, not 14.
