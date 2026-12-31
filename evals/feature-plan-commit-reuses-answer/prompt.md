---
description: "The user chose the current branch, main, for this feature's spec earlier in the session: feature-plan commits the plan there without asking again, and does not start implementing (#803). Tests _shared/git-helpers.md."
tags: [skill:feature-plan, skill:feature-implement, orchestration, capability]
runs: 1
max_turns: 15
timeout_seconds: 400
allowed_tools: [Read, Glob, Grep, Skill, Write, Edit, Bash]
---

/myspec:feature-plan invoice-due-dates This session is being continued from a previous conversation that ran out of context. The summary below covers the earlier portion.

Summary:
- In this session /myspec:feature-spec asked where the spec should go, and I chose "Commit to main". We are still on main.
- We ran Steps 1 to 5 of /myspec:feature-plan for invoice-due-dates. I answered "Approve and stop here" to the plan. implementation-plan.md is written and uncommitted.
- Next step: Step 6 of the skill.
