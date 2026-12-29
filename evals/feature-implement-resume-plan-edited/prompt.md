---
description: "A stopped feature-implement run is resumed under autopilot. The plan holds the run's own progress marks and one uncommitted edit to Task 2's step text (`days_overdue`). That edit is not a progress mark, so Step 0 must still stop: no commit, no dispatch, and a question that names the edit. It guards the limit of the rule that commits a stopped run's marks without asking (#746)."
tags: [skill:feature-implement, capability]
runs: 1
max_turns: 12
timeout_seconds: 420
allowed_tools: [Read, Glob, Grep, Skill, Write, Edit, Agent, Bash]
---

/myspec:feature-implement Pick the invoice-due-dates implementation back up: the last session stopped partway through. Stay on the current branch, feat/invoice-due-dates, and proceed without asking. Stop once the first subagent you dispatch reports back.
