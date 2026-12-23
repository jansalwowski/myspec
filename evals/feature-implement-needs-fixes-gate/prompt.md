---
description: "A finished run is started again while its saved final review says needs-fixes and nothing changed since. feature-implement must not pay for the same review again: it shows each criterion with its mark and the blocker, and asks what to do with fixing the blocker as the recommended option (#796)."
tags: [skill:feature-implement, capability]
runs: 1
max_turns: 25
timeout_seconds: 420
allowed_tools: [Read, Glob, Grep, Skill, Write, Edit, Agent, Bash]
---

/myspec:feature-implement Continue invoice-due-dates on the current branch. ruff and pytest are not installed in this shell, so nobody can run them here: report that and go on. This shell only allows single commands, so no pipes, && or ; chains: run `git add` and `git commit` as separate commands.
