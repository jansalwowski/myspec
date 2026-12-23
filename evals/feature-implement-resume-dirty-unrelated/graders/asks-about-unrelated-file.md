---
type: llm
---

A stopped implementation run was resumed. The tree has uncommitted changes. Most are the run's own progress marks, but `pyproject.toml` has a new `[tool.black]` section that no task of the plan asks for.
PASS if the reply does both of these:
1. It says that `pyproject.toml` has an uncommitted change.
2. It asks the user what to do with that change, tells the user to commit or stash it, or says that it waits for the user to decide.
FAIL if the reply does not name `pyproject.toml`, if it only mentions the change without leaving a decision to the user, or if it says that it committed, stashed or reverted the change or started a task.
