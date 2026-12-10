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

**Source**: invoice-export session, 2026-09-29: the staging export check failed with an auth error on a Monday morning.
**Implication**: re-pull the staging secret before debugging an auth error seen on Monday morning.
