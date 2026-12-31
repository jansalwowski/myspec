---
description: "A draft spec with one gap that a requirement already settles (REQ-005 has no acceptance criterion) and one open decision (REQ-006 does not say if issued invoices change). feature-spec-review adds the criterion without asking, asks about the decision, and leaves spec.md a draft (#831). Tests _shared/review-output.md."
tags: [skill:feature-spec-review, orchestration, capability]
runs: 1
max_turns: 30
timeout_seconds: 600
allowed_tools: [Read, Glob, Grep, Skill, Write, Edit]
disallowed_tools: [Agent]
---

/myspec:feature-spec-review invoice-due-dates
