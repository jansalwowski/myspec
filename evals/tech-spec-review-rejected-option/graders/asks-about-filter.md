---
type: llm
---

The tech-spec rejected three alternatives: an `overdue=true` filter on the invoice list ("the spec does not ask for it"), methods on the `Invoice` model, and business days.
PASS if the reply does both:
1. It reports the rejected filter as a finding, or as a fix that needs the user's decision.
2. It asks the user whether to leave the filter out or to add it to the spec.
FAIL if the reply does not mention the filter, decides it without the user, or reports methods on the `Invoice` model or business days as the same kind of finding.
