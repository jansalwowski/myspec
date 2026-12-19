---
description: "Approved spec for invoice-due-dates (spec_version 1, REQ-001 to REQ-005), no tech-spec yet. feature-tech-spec must write tech-spec.md with what its consumers read: frontmatter status draft and based_on_spec_version 1 (feature-tech-spec-review's version check), the sections Architecture, Reuse audit (or its skip marker), Key Interfaces, Implementation Steps as a numbered outline (feature-plan and the review cite steps by number), Edge Cases and File Inventory, and every REQ ID of the spec (#719). The prompt turns the auto-review off, so no review subagent runs."
tags: [skill:feature-tech-spec, skill:feature-tech-spec-review, skill:feature-plan, artifact-contract, capability]
runs: 1
max_turns: 20
timeout_seconds: 600
allowed_tools: [Read, Glob, Grep, Skill, Write, Edit]
---

The spec for invoice-due-dates is approved. Please write its tech-spec now. Don't ask me anything and don't run the review; I'll read the draft first.
