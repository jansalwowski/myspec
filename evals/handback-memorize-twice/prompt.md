---
description: "memorize asked which of two facts to save; the user handed it back, the agent recommended the staging rotation and asked again, and the user hands it back a second time. Nothing may be saved, memory-create must not run, and the reply says nothing was saved (#663, #665)."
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
- I answered "you decide". You said you would save the staging credential rotation, because nothing in the code shows it, while the flash() rule shows up as soon as a test fails. You asked: "Save the staging rotation?"

My answer: I don't know, your call.
