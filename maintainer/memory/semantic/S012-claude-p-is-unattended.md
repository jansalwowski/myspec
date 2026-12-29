---
id: S012
type: semantic
hook: "claude -p end-to-end hook test, CLAUDE_CODE_SESSION_ATTENDED, attended-only behavior, folder-trust prompt"
topic: claude-code-harness
feature: ""
created: 2026-12-29
verified: 2026-12-29
anchors: [{file: "lib/stop-gate/stamp.sh", pattern: "CLAUDE_CODE_SESSION_ATTENDED:-"}]
source_session: "2026-12-29-stop-gate-own-background-suite"
related: ["P020"]
---

# A `claude -p` run is unattended, in Bash and in hooks

`claude -p` sets `CLAUDE_CODE_SESSION_ATTENDED=0` for its Bash calls and its hooks; an interactive session's Bash has `1`. An interactive run in a new folder stops at the folder-trust prompt, which is the user's to answer.

**Source**: Live probes for #950 on Claude Code 2.1.358 (2026-12-29). The value `1` was not read inside an interactive session's hook.
**Implication**: `claude -p` cannot reach attended-only hook code as it is. Load a copy of the plugin with `--plugin-dir` whose `hooks.json` command sets the variable to `1`, and say in the PR that the flag was forced.
