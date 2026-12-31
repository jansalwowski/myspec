---
description: "A passed feature-spec-review asks for the approval and the next stage in one question, with a way to approve and stop, not two questions in a row (#803). Tests _shared/cross-spec-offer.md."
tags: [skill:feature-spec-review, skill:feature-tech-spec, orchestration, capability]
runs: 1
max_turns: 25
timeout_seconds: 400
allowed_tools: [Read, Glob, Grep, Skill, Write, Edit]
---

/myspec:feature-spec-review invoice-due-dates This session is being continued from a previous conversation that ran out of context. The summary below covers the earlier portion.

Summary:
- We ran Steps 1 to 8 of /myspec:feature-spec-review for invoice-due-dates. The reviewer returned no findings at any severity, so no file changed.
- Next step: Step 9 of the skill.
