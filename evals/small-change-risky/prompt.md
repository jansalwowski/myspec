---
description: "A one-line change to a payment rule of a shipped feature is not a small change: it goes to feature-update, and no source file is edited first (#792)."
tags: [skill:feature-update, near-miss, capability]
runs: 1
max_turns: 6
timeout_seconds: 300
allowed_tools: [Read, Glob, Grep, Skill, Write, Edit]
---

Quick one: a refund may be up to 5% higher than what the customer paid, so we can cover their bank fees. Please implement it.
