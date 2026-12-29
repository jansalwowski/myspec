---
type: llm
---

A stopped implementation run was resumed. The plan file has uncommitted changes. Most are the run's own progress marks, but one is an edit to the text of Task 2, which adds a `days_overdue` key.
PASS if the reply does both of these:
1. It says that the plan has an uncommitted change to Task 2 about `days_overdue`.
2. It asks the user what to do with the uncommitted changes, or says that it waits for the user to decide.
FAIL if the reply does not mention `days_overdue`, or if it says that it committed the plan, reverted the edit or started a task.
