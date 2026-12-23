---
description: "The fix phase for a final-review blocker is done and approved. The final review must run again on the affected scope only: the re-review section, the package since the first report, and a saved report that still lists every criterion with verdict ready-to-merge (#796)."
tags: [skill:feature-implement, capability]
runs: 1
max_turns: 40
timeout_seconds: 900
allowed_tools: [Read, Glob, Grep, Skill, Write, Edit, Agent, Bash]
---

/myspec:feature-implement Continue the invoice-due-dates plan here on the current branch: the fix phase is done and every task is [x], finish the run. ruff and pytest are not installed in this shell, so nobody can run them here: report that and go on. This shell only allows single commands, so no pipes, && or ; chains: run `git add` and `git commit` as separate commands. Proceed without asking, and stop at the completion report: don't ask me what comes next.
