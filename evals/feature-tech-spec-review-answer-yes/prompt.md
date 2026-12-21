---
description: "The user answered feature-spec's auto-review question with Yes earlier in the session. feature-tech-spec must use that answer: write the tech-spec and run feature-tech-spec-review without asking again (#803). The prompt starts the skill by its command and gives the earlier answer in a compaction summary, because a run has one user turn."
tags: [skill:feature-tech-spec, skill:feature-tech-spec-review, orchestration, capability]
runs: 1
max_turns: 30
timeout_seconds: 600
allowed_tools: [Read, Glob, Grep, Skill, Write, Edit, Agent]
---

/myspec:feature-tech-spec invoice-due-dates This session is being continued from a previous conversation that ran out of context. The summary below covers the earlier portion.

Summary:
- We ran /myspec:feature-spec for invoice-due-dates in this session. You asked "Run the review automatically once each draft is written (this spec, and its tech-spec later)?" (header "Auto-review") and I answered "Yes, review before showing me".
- spec.md is finished, reviewed and approved. I chose /myspec:feature-tech-spec as the next step.
- Next step: write the tech-spec.
