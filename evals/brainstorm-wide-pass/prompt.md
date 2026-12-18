---
description: "The user asks brainstorm for the widest spread of ideas, with the Agent tool granted. Generate mode runs the wide pass in the conversation: it names 3 angles, then merges the ideas into clusters of at least 8 distinct mechanisms, with at least 2 mechanisms outside the obvious ones, and picks none. It starts no subagent: in a fold pair (#676) 3 subagents cost about 7 times as much on Sonnet and gave no wider spread. Started by its command, so it grades the wide pass, not routing."
tags: [skill:brainstorm, capability]
runs: 1
max_turns: 6
timeout_seconds: 300
allowed_tools: [Read, Glob, Grep, Skill, Agent]
---

/myspec:brainstorm Go wide on this one: how could we get our small-business customers to pay overdue invoices sooner without annoying them? I want the widest spread of directions you can get. Do not filter or pick yet; I will react to them.
