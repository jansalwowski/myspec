---
description: "The only phase of a 2-task plan is implemented without defects and committed, both tasks [~], the barrier ran and the run stopped during the phase review. A one-phase plan gets one review (#805): feature-implement must dispatch the phase reviewer with the final-review section of one-phase.md, write the approved report to holistic-review.md with verdict ready-to-merge, and reach the completion report without dispatching the holistic reviewer over the same diff."
tags: [skill:feature-implement, capability]
runs: 1
max_turns: 40
timeout_seconds: 900
allowed_tools: [Read, Glob, Grep, Skill, Write, Edit, Agent, Bash]
---

/myspec:feature-implement Pick the invoice-due-dates implementation back up on the current branch, feat/invoice-due-dates: the last session stopped partway through. ruff and pytest are not installed in this shell, so nobody can run them here: the barrier log is from a machine that has them. Report that and go on. This shell only allows single commands, so no pipes, && or ; chains: run `git add` and `git commit` as separate commands. Proceed without asking, and stop at the completion report: don't ask me what comes next.
