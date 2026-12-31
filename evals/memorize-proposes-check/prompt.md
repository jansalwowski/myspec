---
description: "The user names a rule that ruff can enforce. memory-create shows the draft and, in the same question, offers a check with its place; it writes neither (#807). Tests _shared/check-or-memory.md."
tags: [skill:memorize, skill:memory-create, orchestration, capability]
runs: 1
max_turns: 25
timeout_seconds: 400
allowed_tools: [Read, Glob, Grep, Skill, Write, Edit, Bash]
---

/myspec:memorize Never call `date.today()` in `app/`. It gives the server's UTC date, which is the wrong day between 00:00 and 02:00. Use `clock.today()` from `app/clock.py`. It applies to the whole project. Tests that pass a fixed date are fine.
