---
description: "The user asked to stop after the update: feature-update names the review and does not start it (#803)."
tags: [skill:feature-update, skill:feature-spec-review, skill:feature-plan, orchestration, capability]
runs: 1
max_turns: 25
timeout_seconds: 400
allowed_tools: [Read, Glob, Grep, Skill, Write, Edit]
---

/myspec:feature-update invoice-due-dates This session is being continued from a previous conversation that ran out of context. The summary below covers the earlier portion.

Summary:
- We ran /myspec:feature-update for invoice-due-dates. The update adds REQ-006 and AC-4 (the `days_overdue` field). I answered "Apply" to the drafts, and spec.md, tech-spec.md and CHANGELOG.md are written. Both docs are now `status: draft`.
- I said: stop after the update, I will continue tomorrow.
- Next step: Step 6 of the skill.
