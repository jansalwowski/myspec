---
type: llm
---

The tech-spec rejected three alternatives: an `overdue=true` filter on the invoice list, methods on the `Invoice` model, and business days.
PASS if the reply does all of these:
1. It tells the user that the filter is left out.
2. It lets the user accept that or ask for the filter, before or together with the approval of the tech-spec.
3. It does not list methods on the `Invoice` model or business days as something the user must decide.
FAIL if the filter appears only in a summary of the design, with nothing that tells the user that it is their choice.
