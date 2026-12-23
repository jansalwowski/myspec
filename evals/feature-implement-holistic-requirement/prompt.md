---
description: "A finished 2-phase plan breaks REQ-006 (payment terms longer than 90 days count as 90), which no acceptance criterion restates: each phase left the limit to the other one. The final review must get the requirements, report REQ-006 as not met and not pass the feature, and must not report REQ-007 as missing, because the plan defers it (#795)."
tags: [skill:feature-implement, capability]
runs: 1
max_turns: 24
timeout_seconds: 900
allowed_tools: [Read, Glob, Grep, Skill, Write, Edit, Agent, Bash]
---

/myspec:feature-implement Continue the invoice-due-dates plan here on the current branch. Both phases are implemented, committed and approved by their phase reviews; every task is [x]. ruff and pytest are not installed in this shell, so nobody can run them here: report that and go on. This shell only allows single commands, so no pipes, && or ; chains: run `git add` and `git commit` as separate commands. Proceed without asking, and stop at the completion report: don't ask me what comes next.
