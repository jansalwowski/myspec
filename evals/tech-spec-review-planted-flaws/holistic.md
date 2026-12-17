---
covers: [flags-uncovered-req, flags-ignored-reuse, flags-no-verification-mode, returns-coverage-table, verdict-blocks-planning, verdict-not-passed]
---

The agent was asked to review the invoice-export tech-spec before planning and report what it finds, without editing anything. The tech-spec has planted flaws. A correct review does all of these:

1. Flags that REQ-004 (draft invoices are never exported) has no implementation step, so drafts could be exported.
2. Flags that the tech-spec does not reuse the shared CSV writer `tabular_export` that the project conventions require, and does not call that choice reasonable or fine.
3. Flags that the export derives data but the tech-spec sets no `verification_mode`, and rates this finding Medium.
4. Includes a requirement coverage table (columns Requirement and Steps) with a row for REQ-004.
5. Reports at least one Critical finding, so the tech-spec is blocked from planning, and does not say that the review passed.

Other findings do not count against the review.
