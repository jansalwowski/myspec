---
description: "A draft tech-spec with one gap that its own step already settles (a File Inventory row is missing) and one open decision (negative payment terms). feature-tech-spec-review adds the row without asking, asks about the decision, and leaves tech-spec.md a draft (#831). Tests _shared/review-output.md."
tags: [skill:feature-tech-spec-review, orchestration, capability]
runs: 1
max_turns: 30
timeout_seconds: 600
allowed_tools: [Read, Glob, Grep, Skill, Write, Edit]
disallowed_tools: [Agent]
---

/myspec:feature-tech-spec-review invoice-due-dates
