---
session_id: ""
topic: "Stop passes beside the session's own background suite (#950)"
feature: ""
mode: implementation
started: 2026-12-29 20:34
status: completed
auto_created: false
worktree: ""
---

<!-- Live logs live in .claude/state/sessions/ (gitignored, primary checkout); archives in maintainer/memory/sessions/archive/ of the main checkout too -->

# Session: Stop passes beside the session's own background suite (#950)

## Context
Assess issue #950, then implement it: let the main session's stop pass while its own background verify-suite run is live. Session e8b95dfc. Merged as PR #958 (5be3c16b).

## Log

| # | Action | File(s) | Result | Attempt | Type | Note |
|---|--------|---------|--------|---------|------|------|
| 1 | Probe the live Stop payload and wake-up with claude -p |  | 💡 | 1 | S | background_tasks holds the command; a failed task also starts a new turn, stop_hook_active false |
| 2 | Match by lock session id plus a running shell task | lib/stop-gate/stamp.sh, hooks/verify-before-stop.sh, lib/json-read.mjs | ✅ | 1 | E | Each condition turned off fails its tests |
| 3 | Interactive end-to-end run |  | ❌ | 1 | S | Stopped at the folder-trust prompt; ran claude -p with the attended flag forced on instead |
| 4 | Independent review, five findings fixed | lib/stop-gate/stamp.sh, lib/stop-gate/report.sh | ✅ | 1 | P | Substring match let unrelated tasks pass |
| 5 | Two timing failures in the local no-jq suites |  | ✅ | 1 | P | Load about 37; a side-by-side rerun passed on branch and main |
| 6 | Edited source through Python scripts |  | ❌ | 1 | P | The hooks recorded no write, so no log was created automatically |

<!-- Result: ✅ Success | ❌ Failed | 💡 Discovery -->
<!-- Attempt: Increment when repeating same approach. Escalate at 3+ -->
<!-- Type: P = procedural | S = semantic | E = episodic -->

## Insights
[Notable discoveries during work — fill as you go]

## Outcome
**What worked**: The main session's stop passes, unverified and with the checkout still armed, when the suite lock names this session, a running background shell task has `verify-suite.sh` as a word with no lone `&`, and the session is attended. Merged as PR #958; issue #950 is closed.

**Root cause**: The gate blocked beside every live suite because the lock held only a pid, so it could not tell the session's own run from another session's.

**Verified**: CI green on the merged head. End to end with `claude -p` and the real hook, attended flag forced on: the first stop passed unverified, the task's end started a new turn, and that turn's stop reused the run.

**Not verified**: a real interactive session, and stopping the suite from `/tasks`.

**Key insights**:
- `CLAUDE_CODE_SESSION_ATTENDED` is 0 under `claude -p`, in Bash and in hooks.
- A match on a command's text needs a word boundary and a check for a detached run.
- The source edits went through Python scripts and the hooks recorded no write for this session. The cause of that miss was not established.

## Extraction Candidates
<!-- Fill on session-complete — proposed typed memories -->
- [ ] [type] description

## Files touched
<!-- Appended by mark-code-changed.sh on every code edit; keep this section last. A skill recognises its own session by the paths it edited. -->
