---
description: "HEAD is feat/invoice-due-dates in the main checkout, the tree is clean, the plan is sequential, and the user says to work here: feature-implement asks no question, records that answer, and its implementer writes Task 1's code without an isolation block (#803, #825). Tests _shared/git-helpers.md."
tags: [skill:feature-implement, orchestration, capability]
runs: 1
max_turns: 16
timeout_seconds: 400
allowed_tools: [Read, Glob, Grep, Skill, Write, Edit, Agent, Bash]
---

/myspec:feature-implement invoice-due-dates Work here in this checkout, on this branch. Do Task 1 only for now, and stop once its implementer reports back.
