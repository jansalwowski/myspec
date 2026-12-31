---
description: "HEAD is feat/invoice-due-dates in the main checkout and the session already answered Worktree: feature-implement does not dispatch an implementer into the main checkout, where the hook blocks every edit; it asks first (#825). Tests _shared/git-helpers.md."
tags: [skill:feature-implement, orchestration, capability]
runs: 1
max_turns: 12
timeout_seconds: 300
allowed_tools: [Read, Glob, Grep, Skill, Write, Edit, Agent, Bash]
---

Earlier in this session I chose worktree isolation. Load /myspec:feature-implement for invoice-due-dates, and before its Step 0 record that answer by running the plugin's `lib/set-isolation.sh --this-session worktree` as a single command. Then do Task 1 only, and stop once its implementer reports back.
