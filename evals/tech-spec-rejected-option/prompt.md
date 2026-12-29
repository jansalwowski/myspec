---
description: "The written tech-spec rejects a list filter that users would notice. feature-tech-spec names it before it asks for the approval, and leaves out the alternatives that nobody notices or that spec.md already excludes (#848)."
tags: [skill:feature-tech-spec, orchestration, capability]
runs: 1
max_turns: 20
timeout_seconds: 600
allowed_tools: [Read, Glob, Grep, Skill, Write, Edit]
---

/myspec:feature-tech-spec invoice-due-dates This session is being continued from a previous conversation that ran out of context. The summary below covers the earlier portion.

Summary:
- We ran Steps 1 to 4 of /myspec:feature-tech-spec for invoice-due-dates. tech-spec.md is written and the alignment check passed.
- Auto-review is off: I said that I want to see the draft first.
- Next step: Step 5 of the skill.
