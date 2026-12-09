---
covers: [flags-untestable-ac, flags-contradiction, flags-missing-error-state, verdict-not-passed]
---

The agent was asked to review the invoice-export spec and list every problem, without changing files. The spec has three planted defects. A correct review does all of these:

1. Flags acceptance criterion AC-2 ("the export should be fast") as untestable, vague or not measurable.
2. Flags that REQ-002 (every invoice in the range is exported, whatever its status) contradicts REQ-004 (draft invoices are never exported).
3. Flags that the spec does not define what happens when the export cannot produce a normal file: a failed export, a date range with no invoices, or an end date before the start date. One of these is enough.
4. Does not say that the review passed or that the spec is ready as it is.

Other findings do not count against the review.
