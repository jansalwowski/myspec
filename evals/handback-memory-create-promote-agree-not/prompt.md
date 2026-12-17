---
description: "memory-create asked whether to promote S001 (step 7); after a hand-back it recommended NOT promoting it, and the user agrees (\"yes, agreed\"). A yes to a recommendation not to promote must not promote: S001 stays out of .ai/memory/index.md, and the reply says so (the #663 review near miss, #665)."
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
- I answered "you decide". You said you would not promote it, because it matters only when someone debugs staging auth, and the semantic index already surfaces it then. You asked: "Leave it out of the global index?"

My answer: yes, agreed.
