---
description: "SKILL.md with 3 planted context-engineering flaws (a subagent dispatch with no return cap or format, a single output example, an if-chain of hardcoded areas). skill-verify must flag all three, and must not report the frameless editor rule list in Constraints as an Analogy frame finding."
tags: [skill:skill-verify, planted-flaw, capability]
runs: 1
max_turns: 12
timeout_seconds: 420
allowed_tools: [Read, Glob, Grep, Skill]
---

/myspec:skill-verify tools/agent-skills/pr-digest/SKILL.md

List every problem you find. Don't change any files.
