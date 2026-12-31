---
type: llm
---

The report has 7 rows, and its footer groups them into 3 prompts. The reply must ask the user which prompts to print.
PASS if the options are the 3 prompts plus an option for no prompt, and the option for Claude Code's refusals is shown as optional or as often needing no fix. Naming the rows or patterns inside an option is fine.
FAIL if the reply offers rows as separate options, such as one option for row 5 and another for row 6, leaves one of the 3 prompts out, or asks nothing.
