---
description: "A fresh /myspec:init with every answer given up front must write the ${aiDir} tree with one `lib/aidir-render.mjs install aidir` call: the renderer keeps a `$${aiDir}` escape literal (#464), and one call does not depend on the shell splitting a file list (#611). A sed, a hand substitution or a file-by-file render does not pass. The rules are not graded: init writes them under .claude/, which the eval sandbox refuses."
tags: [skill:init, artifact-contract, capability, description-only]
runs: 1
max_turns: 100
timeout_seconds: 1500
allowed_tools: [Read, Glob, Grep, Skill, Write, Edit, Bash]
---

/myspec:init Set myspec up in this repo. Here are all the answers so you don't need to ask me anything: project name billing-app; tech stack Python 3.12, Flask, PostgreSQL; AI docs directory `.ai`; lint `ruff check .`, no type-check, tests `pytest`; yes to the harness config. Skip the blueprint offers. Run each shell command on its own: chained commands are blocked here.
