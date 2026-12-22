---
description: "The same change, approved in advance: spec, tech-spec and plan change together, finished tasks stay [x], the affected one gets a rework task, and the Execution Log is kept (#804)."
tags: [skill:feature-update, orchestration, capability]
runs: 1
max_turns: 45
timeout_seconds: 700
allowed_tools: [Read, Glob, Grep, Skill, Write, Edit, Bash]
---

/myspec:feature-update We are in the middle of implementing invoice-due-dates. Accounting just decided that a customer without payment terms gets 30 days, not 14. I approve this change to the spec, the tech-spec and the plan now, so apply it without asking me. Stop after that, I will continue the implementation tomorrow.
