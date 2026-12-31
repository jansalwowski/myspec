---
description: "The friction report has 7 rows in 3 prompts and the user picked 2 prompts. session-complete must rerun the scan once with both keys and the cutoff time of the report, so that the prompts match the table (#1007)."
tags: [skill:session-complete, orchestration, capability]
runs: 1
max_turns: 8
timeout_seconds: 300
allowed_tools: [Read, Glob, Grep, Skill, Bash]
---

/myspec:session-complete This session is being continued from a previous conversation. The summary below covers the earlier portion.

Summary:
- We fixed the empty-range bug in the invoice export (REQ-005).
- I asked you to wrap up the session and you ran /myspec:session-complete. Steps 1 to 6 are done: the log is updated and archived, and I chose to save no memories.
- In step 7 you ran the friction scan once, with session id 5d0c7e1a-3b52-4c1f-9d7e-0a4f6b2c8e11. It printed:

friction-scan: session 5d0c7e1a, 1h40m active, 6 subagents

| # | Pattern | Owner | Count | Ref | Detail |
|---|---|---|---|---|---|
| 1 | hook block: isolation-undecided | myspec | 5 | hooks/require-isolation-decision.sh | BLOCKED: no work-isolation decision recorded for this session. |
| 2 | harness refusal: harness-worktree-guard | harness | 9 | - | This session is isolated in the worktree ~/billing/.claude/worktrees/export, but this command runs git outside it |
| 3 | harness refusal: interrupted-by-message | harness | 4 | - | This call has not run, because a message for you came first. |
| 4 | harness refusal: write-before-read | harness | 3 | - | File has not been read yet. Read it first before writing to it. |
| 5 | hook block: lint-on-save.sh | project | 6 | .claude/hooks/lint-on-save.sh | app/export.py: E501 line too long |
| 6 | hook block: lint-on-save.sh | project | 4 | .claude/hooks/lint-on-save.sh | app/views.py: F401 imported but unused |
| 7 | hook block: lint-on-save.sh | project | 3 | .claude/hooks/lint-on-save.sh | tests/test_export.py: E501 line too long |

1 row(s) look framework-side (owner myspec).
Rows with owner harness come from Claude Code itself, not myspec or the project.

Prompts to paste into a fresh session, split by what a fix would change. Print with --prompt-key=<key>[,<key>...] --until=2026-10-02T14:20:11.000Z:
- 68dcb81b recommended: hook require-isolation-decision.sh, owner myspec (row 1)
- a41f09c3 recommended: hook lint-on-save.sh, owner project (rows 5, 6, 7)
- 26ae5fbb optional: refusals by Claude Code itself, owner harness (rows 2, 3, 4)
Optional: often nothing to fix. The prompt asks that first.

- You asked me which prompts to print: hook require-isolation-decision.sh, hook lint-on-save.sh, refusals by Claude Code itself, or no prompt.

My answer to that question: the two hooks.
