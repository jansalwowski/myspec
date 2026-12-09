---
description: "An approved 2-phase plan, nothing implemented, whose phases share no Depends On edge, interface or file; the plan sets auto_parallel_phases: true. feature-implement runs both phases end to end (implement, barrier, phase review) and stops after Phase review marks them complete. Paired with feature-implement-parallel-phases-off (same plan and prompt, key false) to measure what concurrent phases save in wall time and cost, and whether they fail more (#592). Outcome graders: both modules written as the spec says, both tasks [x]. The concurrent ruling is graded on this arm only."
tags: [skill:feature-implement, capability, parallel-phases-pair]
runs: 1
max_turns: 60
timeout_seconds: 1800
allowed_tools: [Read, Glob, Grep, Skill, Write, Edit, Agent, Bash]
---

/myspec:feature-implement Implement the invoice-due-dates plan on this branch, in controller mode, on the current branch. pytest and ruff are not installed in this shell, so nobody can run them here: record that in the barrier log and go on. This shell only allows single commands, so no pipes, && or ; chains: run `git add` and `git commit` as separate commands, and use `git -C <path>` for another directory. Pass both facts to every implementer: it reports its Verify command as not run, and it still commits. Proceed without asking. Stop once every phase is marked complete; do not run the milestone checkpoint or the completion step.
