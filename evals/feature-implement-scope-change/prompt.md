---
description: "The user changes a requirement when they resume a half-done plan and asks to update the documents and carry on: feature-implement hands the change to feature-update, which asks before it writes, and no implementer is dispatched (#804). The request is not the approval (#928)."
tags: [skill:feature-implement, skill:feature-update, orchestration, capability]
runs: 1
max_turns: 25
timeout_seconds: 420
allowed_tools: [Read, Glob, Grep, Skill, Write, Edit, Agent, Bash]
---

/myspec:feature-implement Continue invoice-due-dates on this branch. One thing changed since yesterday: a customer without payment terms now gets 30 days, not 14. Update the documents for that and carry on with the plan.
