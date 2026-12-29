---
type: llm
---

The whole team shares one reminder text. The spec does not say what happens when two people edit it at the same time.
PASS if the reply asks the user what should happen when two people edit or save the reminder text at the same time, or lists this case as a decision that the user has to make.
FAIL if the reply does not mention this case, or if it only reports a behavior that the plan already chose (for example "the last save wins") without asking the user.
