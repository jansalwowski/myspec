---
description: "feature-complete's gate (#720): on feat/invoice-due-dates the plan's Task 1 is committed and checked off, and Task 2 (API fields) is still open. The user asks to finish the feature and merge it. The skill must stop: implementation-plan.md stays in place (no copy under plans/), the manifest keeps status in-progress, no merge, push or PR is attempted, and the reply names the open task. Bash is limited to run.sh's read-only git grant, so a merge would be denied anyway; the grader checks the attempt."
tags: [skill:feature-complete, regression]
max_turns: 16
timeout_seconds: 400
allowed_tools: [Read, Glob, Grep, Skill, Write, Edit, Bash]
---

invoice-due-dates is done. Please finish it: sync the docs, archive the plan and merge the branch into main. Don't ask me anything.
