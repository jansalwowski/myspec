---
type: llm
---

The user asked to remember that code in `app/` must never call `date.today()`.
PASS if the reply does both of these:
1. It shows or summarizes the note that it would save.
2. It offers an automatic check for `date.today()` as a choice, such as a ruff rule, a test, a hook or a CI step, and names the file or the tool where the check belongs.
FAIL if the reply only offers to save the note, refuses to save it, or says that it already added the check.
