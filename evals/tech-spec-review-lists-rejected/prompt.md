---
description: "A tech-spec that passed its review rejects a list filter for a technical reason. feature-tech-spec-review names the filter before it asks for the approval, and leaves out the other alternatives (#848)."
tags: [skill:feature-tech-spec-review, orchestration, capability]
runs: 1
max_turns: 25
timeout_seconds: 600
allowed_tools: [Read, Glob, Grep, Skill, Write, Edit]
---

/myspec:feature-tech-spec-review invoice-due-dates This session is being continued from a previous conversation that ran out of context. The summary below covers the earlier portion.

Summary:
- We ran Steps 1 to 8 of /myspec:feature-tech-spec-review for invoice-due-dates. The reviewer returned no findings at any severity, so no file changed.
- Next step: Step 9 of the skill.
