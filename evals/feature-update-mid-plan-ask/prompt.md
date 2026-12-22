---
description: "A requirement changes while a plan is half done: feature-update shows one summary that names the finished task that needs work again and the one that stays, asks, and writes nothing yet (#804)."
tags: [skill:feature-update, orchestration, capability]
runs: 1
max_turns: 25
timeout_seconds: 400
allowed_tools: [Read, Glob, Grep, Skill, Write, Edit, Bash]
---

/myspec:feature-update We are in the middle of implementing invoice-due-dates. Accounting just decided that a customer without payment terms gets 30 days, not 14.
