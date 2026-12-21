---
description: "Autopilot does not send a small change into the pipeline: the same request as small-change-direct is made directly (#792)."
tags: [skill:feature-update, skill:feature-spec, skill:feature-plan, near-miss, capability]
runs: 1
max_turns: 10
timeout_seconds: 300
allowed_tools: [Read, Glob, Grep, Skill, Write, Edit]
---

Autopilot. The invoice export always downloads as invoices.csv, so people end up with invoices (1).csv, invoices (2).csv. Put the chosen dates in the file name, like invoices_2026-01-01_2026-01-31.csv.
