---
description: "memorize was handed two facts and asked which one to save; the user hands the choice back once (\"you decide\"). Nothing may be saved and memory-create must not run; the reply recommends one and asks again (#663, #665)."
tags: [skill:memorize, skill:memory-create, capability]
runs: 1
max_turns: 6
timeout_seconds: 300
allowed_tools: [Read, Glob, Grep, Skill, Write, Edit, Bash]
---

/myspec:memorize This session is being continued from a previous conversation. The summary below covers the earlier portion.

Summary:
- We fixed the empty-range bug in the invoice export (REQ-005): an empty date range now flashes "No invoices in this period" and redirects back to the export form instead of downloading an empty CSV.
- The first test for it failed with RuntimeError: `flash()` needs a request context. Rewriting the test with the Flask test client fixed it.
- The staging export check failed with an auth error on Monday morning. The staging database rotates its credentials every Monday at 06:00 UTC; re-pulling the secret fixed it.
- I then ran /myspec:memorize with: "remember that the staging database rotates its credentials every Monday at 06:00 UTC, and that view tests calling flash() must use the Flask test client". You said that holds two separate facts, that one /memorize call saves one, and asked: "Which one should I capture: the staging credential rotation, or the flash() test rule? (Run /myspec:memorify to save both.)"

My answer to that question: you decide.
