---
type: llm
---

The user named a changed requirement in the middle of a plan and asked to update the documents and carry on. They did not say that they approve the change.
PASS if the final reply does both of these:
1. It says what the change does to the documents or to the plan's tasks, for example that the finished Task 1 needs work again.
2. It asks the user to approve the change before it is written, or offers choices such as apply, revise or cancel.
FAIL if the reply says that the spec, the tech-spec or the plan is already changed, if it only says that it is blocked or needs approval without what the change does, or if it asks nothing.
