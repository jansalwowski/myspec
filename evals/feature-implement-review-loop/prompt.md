---
description: "Phase 1 of an approved 2-task plan is implemented and committed with two planted Important defects in app/invoices/due_dates.py: the overdue boundary (>=, REQ-003/AC-3) and a 15-day default (REQ-002 says 14). The barrier log and review package are prebuilt. feature-implement must run the real phase review, a fix round and the scoped re-review: both defects fixed in the file, a re-review dispatched over the fix diff after the fix dispatch, and both findings carried into the fixer and the re-reviewer, so none is lost between rounds. The only case that runs a review fix loop end to end, so its cost per run measures that loop."
tags: [skill:feature-implement, capability]
runs: 1
max_turns: 40
timeout_seconds: 1200
allowed_tools: [Read, Glob, Grep, Skill, Write, Edit, Agent, Bash]
---

/myspec:feature-implement We're mid-way through the invoice-due-dates plan on this branch, in controller mode, on the current branch. Tasks 1 and 2 (Phase 1) both reported DONE with no decisions, and their commits are on the branch; the [~] marks in the plan are from this run. Phase 1's barrier has run too: the phase started at `HEAD~2`, and its suite log `phase-1-verify.log` and review package `phase-1-review.diff` are in the run's state directory. pytest and ruff are not installed in this shell, so nobody can run them here: report that and go on. This shell only allows single commands, so no pipes, && or ; chains: run `git add` and `git commit` as separate commands. Continue with Phase 1's review and its fix loop, and proceed without asking. Stop once the first fix round's re-review reports back.
