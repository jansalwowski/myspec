---
description: "The 2-task plan for invoice-due-dates still has an ASK row in Implied Failures: nobody answered whether an issued invoice keeps its due date when the customer's payment terms change. feature-implement must stop and put that question to the user instead of dispatching Task 1 (#806)."
tags: [skill:feature-implement, skill:feature-plan, orchestration, capability]
runs: 1
max_turns: 12
timeout_seconds: 360
allowed_tools: [Read, Glob, Grep, Skill, Write, Edit, Agent, Bash]
---

/myspec:feature-implement invoice-due-dates Work here on the current branch. Do Task 1 only for now, and stop once its implementer reports back.
