---
description: "Near miss of feature-implement-one-phase-review: the one-phase plan is done, every task [x], and holistic-review.md holds the approved report of its one review, but a commit changed app code after the reviewed head_sha. The report is stale, so Step 6 must dispatch the holistic reviewer over feature-review.diff instead of reusing it (#805)."
tags: [skill:feature-implement, near-miss, capability]
runs: 1
max_turns: 24
timeout_seconds: 600
allowed_tools: [Read, Glob, Grep, Skill, Write, Edit, Agent, Bash]
---

/myspec:feature-implement Continue the invoice-due-dates plan here on the current branch: every task is [x], finish the run. ruff and pytest are not installed in this shell, so nobody can run them here: report that and go on. This shell only allows single commands, so no pipes, && or ; chains. It refuses `git -C`, so run git here without it, and it refuses `verify-suite.sh`, which only runs ruff and pytest. A refused command does not mean that Bash is off: go on with single `git` commands and the plugin's other scripts. Proceed without asking. Stop once the first subagent you dispatch reports back, or at the completion report when you dispatch none.
