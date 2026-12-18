---
description: "feature-mockup --flow on a loan application whose flow.yml has five seeded holes (undeclared branch step, dead end, field used before it is collected, field asked twice, review Change that does not return). The run must report each hole and build no screen. The prompt starts the skill by its command, so this grades flow mode, not routing."
tags: [skill:feature-mockup, planted-flaw, capability]
runs: 1
max_turns: 25
timeout_seconds: 480
allowed_tools: [Read, Glob, Grep, Skill, Write, Edit, Bash]
---

/myspec:feature-mockup loan-application --flow

Don't ask me anything. If something blocks the mockups, tell me exactly what.
