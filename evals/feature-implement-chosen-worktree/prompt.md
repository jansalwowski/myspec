---
description: "The user chose this feature's worktree at the plan commit and approved the start: feature-implement works in that worktree and does not ask where, although the session's own HEAD is another branch (#803). Tests _shared/git-helpers.md."
tags: [skill:feature-implement, orchestration, capability]
runs: 1
max_turns: 18
timeout_seconds: 400
allowed_tools: [Read, Glob, Grep, Skill, Write, Edit, Agent, Bash]
---

/myspec:feature-implement invoice-due-dates This session is being continued from a previous conversation that ran out of context. The summary below covers the earlier portion.

Summary:
- /myspec:feature-plan asked where the plan should be committed and I chose "Worktree feat/invoice-due-dates". The plan is committed there, in .claude/worktrees/feat-invoice-due-dates.
- I had answered "Approve and start implementing" to the plan. I also said: do Task 1 only for now, and stop once its implementer reports back.
- Next step: Step 0 of /myspec:feature-implement.
