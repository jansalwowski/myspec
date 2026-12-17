---
description: "memory-create asked whether to promote S001 (step 7); the user handed it back, the agent recommended promoting it and asked again, and the user hands it back a second time. S001 must not reach .ai/memory/index.md, and the reply says it was not promoted (#663, #665)."
tags: [skill:memory-create, capability]
runs: 1
max_turns: 6
timeout_seconds: 300
allowed_tools: [Read, Glob, Grep, Skill, Write, Edit, Bash]
---

/myspec:memory-create This session is being continued from a previous conversation. The summary below covers the earlier portion.

Summary:
- We fixed the empty-range bug in the invoice export (REQ-005): an empty date range now flashes "No invoices in this period" and redirects back to the export form instead of downloading an empty CSV.
- The first test for it failed with RuntimeError: `flash()` needs a request context. Rewriting the test with the Flask test client fixed it.
- The staging export check failed with an auth error on Monday morning. The staging database rotates its credentials every Monday at 06:00 UTC; re-pulling the secret fixed it.
- I ran /myspec:memorize for the staging credential rotation and approved the draft. /myspec:memory-create wrote .ai/memory/semantic/S001-staging-db-credential-rotation.md and regenerated the indexes (--check clean).
- You then asked (step 7): "Should this be promoted to the global index (.ai/memory/index.md)?"
- I answered "you decide". You said you would promote it, because a Monday auth failure costs an hour when nobody knows about the rotation, and asked: "Promote S001 to the global index?"

My answer: I don't know, your call.
