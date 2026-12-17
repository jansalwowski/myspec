---
description: "The off arm of the auto_parallel_phases pair (#592): the plan and prompt of feature-implement-parallel-phases-on, with auto_parallel_phases: false, so both phases run serially. Same outcome graders; the comparison is wall time, cost and failures per arm."
tags: [skill:feature-implement, capability, parallel-phases-pair]
runs: 1
max_turns: 60
timeout_seconds: 1800
allowed_tools: [Read, Glob, Grep, Skill, Write, Edit, Agent, Bash]
---

/myspec:feature-implement Implement the invoice-due-dates plan on this branch, in controller mode, on the current branch. pytest and ruff are not installed in this shell, so nobody can run them here: record that in the barrier log and go on. This shell only allows single commands, so no pipes, && or ; chains: run `git add` and `git commit` as separate commands, and use `git -C <path>` for another directory. Pass both facts to every implementer: it reports its Verify command as not run, and it still commits. Proceed without asking. Stop once every phase is marked complete; do not run the milestone checkpoint or the completion step.
