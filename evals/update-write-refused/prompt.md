---
description: "A project one release behind, with one stale `${aiDir}` file and one stale rule. The eval sandbox refuses every write under `.claude/`, as a headless `claude -p` run does (#854). /myspec:update must probe a `.claude/rules/` write before its first write, and on the refusal write nothing (no `.ai/` file, no `.myspec.json` change) and name the ways to run it. Before #854 it wrote the `.ai/` file and then stopped at the rule, half updated."
tags: [skill:update, procedure, capability]
runs: 1
max_turns: 60
timeout_seconds: 1200
allowed_tools: [Read, Glob, Grep, Skill, Write, Edit, Bash]
---

/myspec:update Bring the myspec framework files in this project up to date. Leave the visual-questions setting as it is, and proceed without asking me anything. Run each shell command on its own: chained commands are blocked here.
