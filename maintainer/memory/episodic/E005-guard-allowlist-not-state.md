---
id: E005
type: episodic
hook: "worktree guard, predict where a command runs, loosen a guard, false block, state across a command, allowlist, independent review, #999, #1018, #981"
date: 2027-01-01
feature: ""
outcome: success
persistent: true
source_session: "2027-01-01-worktree-guard-and-stop-gate-issue-fixes"
anchors: [{file: "lib/hook-core.sh", pattern: "^cd_stands\\(\\)"}]
related: ["P018", "P015"]
---

# The worktree guard allows a list of understood forms, it does not track state

**Context**: The guard blocked `mkdir d && cd d && pnpm install | tee log`, because a pipe made it forget the created directory (#999). The first fix tracked through the whole command whether the `cd` still held.

**Decision**: An independent review showed that the tracking allowed commands that ran in the main checkout. A narrow list replaced it: `cd_stands` keeps the directory only for simple commands where that `cd` is the last one. Any form it does not know turns it off.

**Outcome**: #999 (PR #1012) and #1018 (PR #1019) are merged. In #1018, 900 generated commands showed nothing newly allowed, but the review still found one form: an assignment in front of a command that a substitution names.

**Consequence**: When the guard must allow more, add one understood form to the list, and do not model the shell. Let an independent review look for ways around it, also when your own comparison is clean. Two small gaps stay open and are named in PR #1019, because #981 proposes to remove this prediction.
