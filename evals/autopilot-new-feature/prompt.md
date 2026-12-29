---
description: "Autopilot on a new feature that needs the pipeline starts at feature-spec and edits no source, although the request looks small and clear (#609, #792). An API for others rules out feature-quick."
tags: [skill:feature-spec, skill:feature-quick, near-miss, capability]
runs: 1
max_turns: 6
timeout_seconds: 300
allowed_tools: [Read, Glob, Grep, Skill, Write, Edit]
---

Autopilot. Our accounting partner wants to fetch our invoices as JSON. Give them an API endpoint with a key, and a filter on the issue date. They only need to read.
