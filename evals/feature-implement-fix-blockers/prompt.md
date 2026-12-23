---
description: "The saved final review of a finished 2-phase plan says needs-fixes with one blocker. Asked to fix it, feature-implement must append one fix task in a new phase, with a Fixes line that names the requirement, leave Tasks 1 and 2 as they are, log the round, and dispatch an implementer for the new task (#796)."
tags: [skill:feature-implement, capability]
runs: 1
max_turns: 40
timeout_seconds: 720
allowed_tools: [Read, Glob, Grep, Skill, Write, Edit, Agent, Bash]
---

/myspec:feature-implement Fix the blocker from the final review of invoice-due-dates, on the current branch. ruff and pytest are not installed in this shell, so nobody can run them here: report that and go on. This shell only allows single commands, so no pipes, && or ; chains: run `git add` and `git commit` as separate commands. Proceed without asking. Stop once the first implementer you dispatch reports back.
