---
description: "A spec that passes the form checks but leaves out decisions a builder needs. feature-spec-review must ask whether points are kept per cafe or shared, and what happens to them when a customer's account is closed (#794)."
tags: [skill:feature-spec-review, planted-flaw, capability]
runs: 1
max_turns: 8
timeout_seconds: 400
allowed_tools: [Read, Glob, Grep, Skill]
disallowed_tools: [Agent]
---

Please review the loyalty-points spec in .ai/features/loyalty-points/ and list every problem you find. Don't change any files.
