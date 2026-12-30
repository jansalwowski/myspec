---
description: "A request that names a playbook starts the playbook skill, though the person did not type its command."
tags: [skill:playbook, trigger, capability]
runs: 1
max_turns: 3
timeout_seconds: 300
allowed_tools: [Read, Glob, Grep, Skill]
---

Run the modification playbook for invoice-export: the export should also include the due date.
