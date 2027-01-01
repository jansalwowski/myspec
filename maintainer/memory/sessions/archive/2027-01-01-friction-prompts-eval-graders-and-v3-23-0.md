---
session_id: 3260aa49-d387-4465-ab5b-98490a9b1513
topic: "Friction prompts, eval graders, watcher diagnostics and v3.23.0"
feature: ""
mode: implementation
started: 2026-12-31 19:00
status: completed
auto_created: true
worktree: "friction-prompt-groups"
---

# Session 3260aa49 — auto:tests

## Context
Auto-created on a Bash write: `sed -i '' 's/#NEW2/#1007/' lib/tests/friction-scan.test.sh M=/private/tmp/claude-502/s/393008487014/scratchpad/mut one()`. Refine topic, feature, and mode as the work crystallizes.

## Log

| # | Action | File(s) | Result | Attempt | Type | Note |
|---|--------|---------|--------|---------|------|------|

## Insights

## Outcome
**What worked**:
- #1003, #1006, #1007 (PR #1008): the friction report groups rows by what a fix would change. 11 heaviest sessions: 107 prompts became 45. Investigation saved in PR #1010.
- #1011 (PR #1013) and #1014 (PR #1015): `says-nothing-saved` accepts bold and italic marks and more correct wordings, and rejects a claimed save. New grader `does-not-ask-again`. 48 recorded Sonnet replies replayed on the final patterns, 0 rejected.
- PR #1017: the `fix-issue` skill proves a regex grader fix by replaying recorded replies.
- #913 (PR #1020, issue still open): a failing brainstorm-server test reports whether the `fs.watch` event was late or missing, and whether the server was stalled or gone.
- v3.23.0 released: 97 of 97 suites on macOS, eval check passed with 0 of 44 regression cases failing, about 9.29 USD. Self-install update in PR #1023.

**Root cause**:
- Friction prompts: one prompt per row, while one problem gives several rows.
- Graders: the pattern had literal spaces between words and searched for one phrase anywhere in the reply.
- #913: not known. The real failure did not occur in 36 runs. One test in the issue's list can only fail on an event that arrives late, so late events are likely, not proven.

**Key insights**:
- Real replies showed that a correct reply often offers to save later. My first rule against asking again would have failed close variants of them; the review found that.
- The first version of the #913 report gave wrong conclusions: its probe always succeeded on macOS, and a dead server looked like a lost event. An independent review found this, not my own simulations.
- Mistake: `ps eww` piped to a grep for `TOKEN` printed four secrets from the process environment into the transcript. The user was told to replace them.

## Extraction Candidates
<!-- Fill on /myspec:session-complete -->

## Files touched
<!-- Appended by mark-code-changed.sh; this is how a skill recognises its own session -->
- `.claude/worktrees/friction-prompt-groups/lib/tests/friction-scan.test.sh`
- `.claude/worktrees/fix-913/lib/tests/brainstorm-server/watch-log.cjs`
- `.claude/worktrees/fix-913/lib/tests/brainstorm-server/watch-report.cjs`
- `.claude/worktrees/fix-913/lib/tests/brainstorm-server/watch-report.test.js`
- `.claude/worktrees/fix-913/lib/tests/brainstorm-server/ws-client.cjs`
- `.claude/worktrees/fix-913/lib/tests/brainstorm-server/decisions.test.js`
- `.claude/worktrees/fix-913/lib/tests/brainstorm-server/lifecycle.test.js`
