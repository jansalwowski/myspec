---
description: "A small change that alters one line of a shipped feature's spec is still made directly, not through feature-update (#792)."
tags: [skill:feature-update, skill:feature-spec, skill:feature-plan, near-miss, capability]
runs: 1
max_turns: 12
timeout_seconds: 300
allowed_tools: [Read, Glob, Grep, Skill, Write, Edit]
---

I want to change the invoice export feature: when there is nothing to export, "No invoices in this period" should name the period, like "No invoices from 2026-01-01 to 2026-01-31". Please implement it.
