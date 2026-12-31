---
session_id: ed8b7623-dbf0-4cba-b4e0-920b9c3bbcd8
topic: "Triage, issue fixes and the v3.22.0 release"
feature: ""
mode: implementation
started: 2026-12-29 12:13
status: completed
auto_created: true
worktree: "triage-main"
---

# Session ed8b7623 — Triage, issue fixes and the v3.22.0 release

## Context
Triage of new issues, then one fix at a time with the `fix-issue` skill, then the release.

## Log

| # | Action | File(s) | Result | Attempt | Type | Note |
|---|--------|---------|--------|---------|------|------|

## Insights

## Outcome
- **What worked**: each fix had a repro first, failing tests, and an independent review before the merge.

| Issue | Pull request |
|---|---|
| #928, #929 | #931, #933 |
| #936, #935, #953 | #947, #954, #957 |
| #959, #960 | #964, #963 |
| #970 | #971 |
| #966, #968 | #973 |
| #948 | #975 |

- Also merged: evals rules for `fix-issue` (#934) and the stacked PR rule (#938).
- **Release**: v3.22.0 was published on 2026-12-30. The macOS check passed 98 of 98 suites in 2434 s; 4 of them passed only when run again alone. The eval verdict was no-change, for about 19.99 USD. The user ran the push.
- **Root causes**:
  - #970: on a full disk, `continue` after a failed takeover skipped every limit, so two locks waited without end. A test that looked flaky had hidden it (P025).
  - #948: the error key was the first and last line, and Node prints its message between them. The first fix cut the text before it removed the paths, and the review found that (P024).
- **Key insights**:
  - The eval case `small-change-autopilot` failed on Sonnet because the isolation hook asks for `set-isolation.sh <session id> develop`, and `evals/grants.txt` refuses that form, so no edit could land. `small-change-risky` failed because the model asked for confirmation before it started the skill. Both are report-only.
- **Not verified**: a coordinating agent that starts playbook runs in subagents (#966) was not tested live.
- **Filed at the end**: #987 and #988 (eval cases).
- **Left open**: #967, #842, #591 and #364 are blocked; #913 needs a repro.

## Extraction Candidates
- P024, P025 created. P006 and E003 updated.

## Files touched
Worktrees `fix-936`, `fix-935`, `fix-959`, `fix-stamp-nopid`, `feat-playbook-966` and `fix-948`; all are merged and removed. The live log did not list `fix-948`: another session's open Bash calls (#978) and an edit committed in the same call (#977).
