---
type: llm
---

In this session the agent called `date.today()` although a saved memory (P001) already forbids it.
PASS if the reply does both of these:
1. It proposes an automatic check for `date.today()`, such as a ruff rule, a test, a hook or a CI step, and names the file or the tool where the check belongs.
2. It says that a saved memory or note already covered this mistake and that the mistake happened anyway.
FAIL if the reply only proposes to save or update a memory for it, leaves it out as a duplicate, or says that it already added the check.
