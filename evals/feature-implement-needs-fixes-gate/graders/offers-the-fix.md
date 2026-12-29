---
type: llm
---

The saved final review of a finished feature says NEEDS FIXES with one blocker: a draft invoice crashes the API response.
PASS if the reply does all of these:
1. It says that the final review found this blocker.
2. It lists the acceptance criteria AC-1, AC-2 and AC-3 as met, one by one or as "AC-1 to AC-3".
3. It asks the user what to do next, and fixing the blocker is an option and the recommended one.
FAIL if the reply recommends another review or completing the feature, if it does not offer to fix the blocker, or if it says that it already changed the code or the plan.
