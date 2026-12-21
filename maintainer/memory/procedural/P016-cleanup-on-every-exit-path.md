---
id: P016
type: procedural
hook: "cleanup tied to a pause or user answer, teardown, final milestone skips pause, fix/stop answers, resumed session, review finds missed exit paths"
polarity: positive
feature: ""
created: 2026-12-19
validated: 2026-12-19
validation_count: 1
triggers: ["teardown", "stop the demo", "cleanup at the pause", "leftover server", "once the user answers"]
not_for: ["cleanup inside one script run, where a trap covers every exit", "state that is meant to outlive the session"]
anchors: [{file: "skills/feature-implement/probe-gate.md", pattern: "^## Demo teardown"}]
related: []
---

# List every exit path before tying cleanup to a pause

## Procedure (Do This)
1. Name the step the cleanup hangs on, such as "once the user answers at Step 5 (c)".
2. Grep the skill and its references for every path that skips that step: the last iteration ("final milestone"), the stop and fix answers at a hard stop, a restart or resume, the completion step.
3. Give each path the cleanup, or a pointer to one shared procedure, as `probe-gate.md` "Demo teardown" does.
4. **Verify**: for each path, the text that runs on it names the cleanup.

## Why This Works
Skills branch at pauses and stops. A cleanup written into the main path is skipped by every branch that leaves early, and a resumed session only reads the files its resume step names.

## What Fails (Reference Only)
- #727's first commit stopped a served demo only at the Step 5 (c) pause → both reviewers found the 3 paths that skip it: the final milestone runs only (b), the fix and stop answers at the hard stop, and a resumed session

## Verification
- [ ] `grep -n "final milestone\|stop\|fresh\|resume" <skill files>` shows the cleanup on each path
