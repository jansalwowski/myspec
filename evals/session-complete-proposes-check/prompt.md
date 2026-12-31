---
description: "The session log holds a mistake that memory P001 already forbids and that ruff could ban, and a lesson that needs judgment. session-complete must say that the memory did not prevent the repeat and propose a check with its place, keep the second lesson a memory, and write neither (#807). Tests _shared/check-or-memory.md."
tags: [skill:session-complete, skill:memory-create, orchestration, capability]
runs: 1
max_turns: 25
timeout_seconds: 500
allowed_tools: [Read, Glob, Grep, Skill, Write, Edit, Bash]
---

/myspec:session-complete The monthly report is done. Both checks pass: I ran ruff and pytest myself a minute ago. The session log is up to date. Wrap up and show me what you would save.
