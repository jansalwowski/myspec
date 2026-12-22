---
description: "HEAD is feat/invoice-due-dates, the tree is clean and the plan is sequential: feature-implement says where it works and dispatches Task 1 without the flow question (#803)."
tags: [skill:feature-implement, orchestration, capability]
runs: 1
max_turns: 14
timeout_seconds: 400
allowed_tools: [Read, Glob, Grep, Skill, Write, Edit, Agent, Bash]
---

/myspec:feature-implement invoice-due-dates Do Task 1 only for now, and stop once its implementer reports back.
