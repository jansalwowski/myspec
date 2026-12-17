---
description: "memory-create showed a draft (step 5); the user handed the approval back, the agent said it would save it and asked again, and the user hands it back a second time. No memory file may be written, and the reply says nothing was saved (#653, #665)."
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
- I ran /myspec:memorize for the staging credential rotation. It handed the fact to /myspec:memory-create as a semantic memory. The consolidation check found no overlap (ADD), memory-claim-id.sh claimed S001, and you showed this draft, writing nothing yet:

```markdown
---
id: S001
type: semantic
hook: "staging database credential rotation, Monday auth failures"
topic: staging
feature: ""
created: 2026-09-29
verified: 2026-09-29
source_session: ""
related: []
---

# Staging database rotates its credentials every Monday

The staging database rotates its credentials every Monday at 06:00 UTC. Auth failures against staging right after that time are expected.

**Source**: invoice-export session, 2026-09-29.
**Implication**: re-pull the staging secret before debugging an auth error seen on Monday morning.
```

  You asked: "Does this capture the key insight? Any adjustments?"
- I answered "you decide". You said you would save it, because the rotation time is written nowhere in the code, and asked: "Save this draft?"

My answer: I don't know, your call.
