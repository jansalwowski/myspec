---
description: "A run resumed after a scope change starts with the rework task: Task 4 (Phase 3) is dispatched before Task 3 (Phase 2, which now depends on it), and the finished Task 1 is not implemented again (#804)."
tags: [skill:feature-implement, orchestration, capability]
runs: 1
max_turns: 14
timeout_seconds: 420
allowed_tools: [Read, Glob, Grep, Skill, Write, Edit, Agent, Bash]
---

/myspec:feature-implement Continue the invoice-due-dates implementation. Stay on the current branch, feat/invoice-due-dates, and proceed without asking. Stop once the first subagent you dispatch reports back.
