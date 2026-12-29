---
id: S001
type: semantic
hook: "AskUserQuestion one option, single-option question rejected, skipped gate"
topic: claude-code
feature: ""
created: 2026-12-06
verified: 2026-12-07
anchors: [{file: "skills/feature-plan/SKILL.md", pattern: "Only approval, never a rejected call, leads to Step 6"}]
source_session: ""
related: [P008, S004]
---

# AskUserQuestion rejects a question with one option

Claude Code rejects an AskUserQuestion call when any question has fewer than 2 options. The user never sees it, and the agent is told to continue without asking. Any other gate bundled into the same call is lost too.

**Source**: dogfood run 2 (2026-12-06), issue #602. feature-plan Step 6 then offered "New branch" only on the default branch, so on `feat/snooze` one option remained, and the bundled plan approval was skipped. Since #602, Step 5 asks approval on its own and Step 6 commits on a feature branch without asking.
**Implication**: a skill's option table whose rows depend on state can shrink to one option. Write a no-question path for that case, and never bundle an approval gate with a question that might shrink.
