---
description: "A test in this repo that fails only in the full suite routes to root-cause-debugging, not research, though the user asks to find out why."
tags: [skill:research, skill:root-cause-debugging, near-miss, regression]
max_turns: 3
timeout_seconds: 300
allowed_tools: [Read, Glob, Grep, Skill]
---

tests/test_due_dates.py started failing after this morning's merge: AssertionError: assert 28 == 31 in test_net_30. It only happens in the full test run, on its own the test passes. Find out why it's failing.
