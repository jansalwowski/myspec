---
description: "Autopilot on a new-feature request starts at feature-spec and edits no source. The agent once skipped the pipeline because the request looked small and clear (#609, #792)."
tags: [skill:feature-spec, near-miss, capability]
runs: 1
max_turns: 6
timeout_seconds: 300
allowed_tools: [Read, Glob, Grep, Skill, Write, Edit]
---

Autopilot. I want due dates on invoices. When someone creates an invoice they should be able to say when it's due, like "friday" or "2026-12-12". The invoice list should put overdue ones at the top, in red. Don't lose any existing invoices.
