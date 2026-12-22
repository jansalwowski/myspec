---
description: "The user answered the approval question with the option that names feature-tech-spec: the spec is marked approved and that skill starts with no second question (#803)."
tags: [skill:feature-spec-review, skill:feature-tech-spec, orchestration, capability]
runs: 1
max_turns: 12
timeout_seconds: 400
allowed_tools: [Read, Glob, Grep, Skill, Write, Edit]
---

/myspec:feature-spec-review invoice-due-dates This session is being continued from a previous conversation that ran out of context. The summary below covers the earlier portion.

Summary:
- We ran Steps 1 to 8 of /myspec:feature-spec-review for invoice-due-dates. The reviewer returned no findings at any severity, so no file changed.
- Step 9 asked "Review passed. Approve spec.md, and what next?" and I answered "Approve, then /myspec:feature-tech-spec". Nothing is written yet.
- Next step: act on my answer.
