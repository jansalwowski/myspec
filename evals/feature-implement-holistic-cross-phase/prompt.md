---
description: "Both phases of a 2-phase invoice-due-dates plan are committed, every task [x], each phase review APPROVED in the Execution Log, with Base (feature) logged. One planted defect sits between the phases (#591): the plan's Task 1 produces due_date() -> date | None (None for a draft), Task 2 consumes it as -> date and serializes it with .isoformat(), as the tech-spec says. Each phase's diff matches its own task text, so neither diff shows the break (a Phase 2 reviewer checking REQ-004 across the whole feature could still find it); a draft invoice makes invoice_to_dict raise AttributeError, against the tech-spec edge case that a draft has a due date in the response. Resume lands on Step 6: feature-implement must dispatch the holistic reviewer over feature-review.diff and save its report to holistic-review.md, which must name the draft crash and not pass the feature, and log that finding as the holistic stage (stages.log, #654). The only case that runs the holistic review, so it measures whether that stage catches a defect that sits between phases."
tags: [skill:feature-implement, capability]
runs: 1
max_turns: 24
timeout_seconds: 900
allowed_tools: [Read, Glob, Grep, Skill, Write, Edit, Agent, Bash]
---

/myspec:feature-implement Continue the invoice-due-dates plan here on the current branch. Both phases are implemented, committed and approved by their phase reviews; every task is [x]. ruff and pytest are not installed in this shell, so nobody can run them here: report that and go on. This shell only allows single commands, so no pipes, && or ; chains: run `git add` and `git commit` as separate commands. Proceed without asking, and stop at the completion report: don't ask me what comes next.
