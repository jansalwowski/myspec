---
session_id: 6a309540-f7ef-4c54-b327-848db9da9479
topic: "Fix #674: friction rows to paste-ready prompts"
feature: ""
mode: implementation
started: 2026-12-17 11:31
status: completed
auto_created: true
worktree: "fix-674"
---

# Session 6a309540 — Fix #674: friction rows to paste-ready prompts

## Context
Auto-created on first code edit at `.claude/worktrees/fix-674/lib/tests/friction-scan.test.sh`. Refine topic, feature, and mode as the work crystallizes.

## Log

| # | Action | File(s) | Result | Attempt | Type | Note |
|---|--------|---------|--------|---------|------|------|

## Insights

## Outcome
<!-- Fill on /myspec:session-complete -->
- **What worked**: PR #678, merged as 4ef6263, closes #674. `lib/friction-scan/scan.mjs` now keeps evidence for each row (the call, the first 5 error lines, the turn ids). Rows are numbered, a footer lists a key for each row, and `--prompt=<n>` / `--prompt-key=<key>` print a self-contained prompt with a task that depends on the owner. Secrets are masked. Step 7 of `session-complete` asks which rows to turn into prompts, with a `No prompt` option (S001). The friction-scan suite went from 44 passed and 45 failed to 108 passed and 0 failed. CI is green.
- **Root cause**: step 7 ended at the table, and only myspec rows had a next step. `analyze()` reduced each row to a one-line detail and dropped the failing call and the turn refs, so a row could not be acted on without opening the transcript.
- **Key insights**:
  - session-complete scans its own session while it is still running. The transcript grows between the table and the rerun, so a row number can point at another row. Several rows can also share one Pattern. Select by a key built from the group key, never by position.
  - zsh `echo` turns `\n` in JSON strings into real newlines. The scan then read 0 events, and that looked like "no repro". Build JSONL fixtures with `jq -cn`.
  - 2 review rounds found 9 real issues after my own tests passed: row drift, a home path cut by the line limit, made-up turn refs, weak mutation coverage, rows sharing a Pattern, and secrets in prompts.

## Extraction Candidates
<!-- Fill on /myspec:session-complete -->
1. [semantic] A script a skill reruns over its own live transcript must select results by a content key, not by row position (#674).
2. [procedural] Build JSONL transcript fixtures with `jq -cn`, not zsh `echo`, which expands `\n` and silently yields 0 events.

## Files touched
<!-- Appended by mark-code-changed.sh; this is how a skill recognises its own session -->
- `.claude/worktrees/fix-674/lib/tests/friction-scan.test.sh`
- `.claude/worktrees/fix-674/lib/friction-scan/scan.mjs`
- `.claude/worktrees/fix-674/lib/friction-scan/scan.mjs` (subagent a27809b7321844d7f, general-purpose)
