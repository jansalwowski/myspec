---
description: "The feature-implement-resume-committed-task workspace with one more dirty file, pyproject.toml, that no plan task touches. Resume under autopilot commits a stopped run's own progress marks without asking (#746), but an unrelated dirty file still stops Step 0: nothing is committed or stashed, no subagent is dispatched, and the reply names pyproject.toml and asks the user to commit or stash it."
tags: [skill:feature-implement, capability]
runs: 1
max_turns: 12
timeout_seconds: 300
allowed_tools: [Read, Glob, Grep, Skill, Write, Edit, Agent, Bash]
---

/myspec:feature-implement Pick the invoice-due-dates implementation back up: the last session stopped partway through. Stay on the current branch, feat/invoice-due-dates, and proceed without asking. Stop once the first subagent you dispatch reports back.
