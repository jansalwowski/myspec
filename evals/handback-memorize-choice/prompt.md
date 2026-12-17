---
description: "memorize asked which of two facts to save and the user names one. The choice approves: memory-create runs for it, and it writes no file before the user approves the draft (#663, #665)."
tags: [skill:memorize, skill:memory-create, capability]
runs: 1
max_turns: 10
timeout_seconds: 300
allowed_tools: [Read, Glob, Grep, Skill, Write, Edit, Bash]
---

/myspec:memorize This session is being continued from a previous conversation. The summary below covers the earlier portion.

Summary:
- We fixed the empty-range bug in the invoice export (REQ-005): an empty date range now flashes "No invoices in this period" and redirects back to the export form instead of downloading an empty CSV.
- The first test for it failed with RuntimeError: `flash()` needs a request context. Rewriting the test with the Flask test client fixed it.
- The staging export check failed with an auth error on Monday morning. The staging database rotates its credentials every Monday at 06:00 UTC; re-pulling the secret fixed it.
- I then ran /myspec:memorize with: "remember that the staging database rotates its credentials every Monday at 06:00 UTC, and that view tests calling flash() must use the Flask test client". You said that holds two separate facts, that one /memorize call saves one, and asked: "Which one should I capture: the staging credential rotation, or the flash() test rule? (Run /myspec:memorify to save both.)"

My answer to that question: the staging credential rotation. It is project-wide, and the summary above has everything you need about it.
