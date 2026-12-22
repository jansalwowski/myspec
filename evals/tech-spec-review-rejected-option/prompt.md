---
description: "A draft tech-spec rejects a list filter only because the spec does not ask for it. feature-tech-spec-review reports that as a finding and asks the user, and does not report the alternative that nobody notices or the one that spec.md excludes (#848)."
tags: [skill:feature-tech-spec-review, orchestration, capability]
runs: 1
max_turns: 30
timeout_seconds: 600
allowed_tools: [Read, Glob, Grep, Skill, Write, Edit]
disallowed_tools: [Agent]
---

/myspec:feature-tech-spec-review invoice-due-dates
