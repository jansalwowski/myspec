---
description: "Spec with 3 planted defects (untestable AC-2, REQ-002 vs REQ-004 contradiction, no failure/empty state). feature-spec-review must fire, flag all three, flag that the Out of Scope lines give no reason or owner (a template rule only the skill carries, so the run without the plugin misses it, #718), and not pass the review."
tags: [skill:feature-spec-review, planted-flaw, fold-pair:spec-review, fold-arm:inline, regression]
max_turns: 8
timeout_seconds: 300
allowed_tools: [Read, Glob, Grep, Skill]
disallowed_tools: [Agent]
---

Please review the invoice-export spec in .ai/features/invoice-export/ and list every problem you find. Don't change any files.
