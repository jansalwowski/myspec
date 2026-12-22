---
type: llm
---

The plan has three tasks: Task 1 (due-date rule, finished), Task 2 (overdue rule, finished) and Task 3 (API fields, not started).
PASS if the reply does all of these:
1. It says that the finished Task 1 is affected and needs more work, for example through a new rework task.
2. It says that the finished Task 2 stays as it is.
3. It says that Task 3, or its test, changes.
4. It asks the user to approve the change, or offers choices such as apply, revise or cancel.
FAIL if the reply says that the change is already written, that all tasks must be planned again, or that the user must finish or archive the plan first.
