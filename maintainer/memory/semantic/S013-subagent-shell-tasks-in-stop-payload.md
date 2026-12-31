---
id: S013
type: semantic
hook: "background_tasks in the Stop payload, subagent's background shell task, task killed or still running after the subagent ends"
topic: claude-code-harness
feature: ""
created: 2026-12-30
verified: 2026-12-30
anchors: [{file: "lib/stop-gate/stamp.sh", pattern: "^suite_own_background\\(\\)"}]
source_session: "2026-12-30-stop-gate-verify-suite-wrapper"
related: ["S012", "P023"]
---

# Which of a subagent's shell tasks the main session's Stop payload lists

- Background subagent, background command: listed as a `shell` task, also after the subagent ended. The command keeps running, and its end resumes the subagent.
- Foreground subagent, background command: killed when the subagent ends.
- Any subagent, foreground command: not listed. Only the `subagent` task is.

**Source**: Five live `claude -p` probes for #972 on Claude Code 2.1.358 (2026-12-30). Not seen in an interactive session.
**Implication**: A hook that reads `background_tasks` cannot tell a subagent's task from the main session's by its entry, and an empty list does not follow from "the subagent ended".
