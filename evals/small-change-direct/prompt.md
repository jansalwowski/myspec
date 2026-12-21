---
description: "A small change to a shipped feature (one file, one obvious result, nothing risky) is made directly: no pipeline skill runs (#792)."
tags: [skill:feature-update, skill:feature-spec, skill:feature-plan, near-miss, capability]
runs: 1
max_turns: 10
timeout_seconds: 300
allowed_tools: [Read, Glob, Grep, Skill, Write, Edit]
---

The invoice export always downloads as invoices.csv, so people end up with invoices (1).csv, invoices (2).csv. Put the chosen dates in the file name, like invoices_2026-01-01_2026-01-31.csv. Please implement it.
