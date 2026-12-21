---
session_id: c4ce7312-27cc-4fd2-9121-12ce0d8cdc8c
topic: "Triage and fix ready issues one by one (684 to 727)"
feature: ""
mode: implementation
started: 2026-12-17 15:45
status: completed
auto_created: true
worktree: "fix-684"
---

# Session c4ce7312 — auto:tests

## Context
Auto-created on first code edit at `<repo_root>/.claude/worktrees/fix-684/lib/tests/setup-doctor.test.sh`. Refine topic, feature, and mode as the work crystallizes.

## Log

| # | Action | File(s) | Result | Attempt | Type | Note |
|---|--------|---------|--------|---------|------|------|

## Insights

## Outcome
- **What worked**: /triage then /fix-issue, one issue at a time, worktree from origin/main, /code-review plus one independent review agent, merge on green CI. Merged PRs: #689 (#684), #691 (#686), #698 (bash 3.2 Linux CI), #699 (#685), #702 (#600), #704 (#603), #708 (#681), #709 (#706), #711 (#710), #728 (#727), #730 (#726). Closed with no code: #687; tracker #690 after its children. #591 got a prompt-level test only; #677 stays blocked on data.
- **Root cause**: per issue, in each PR body. Last two: the probe executor had no rule to stop what it started and nothing stopped a served demo (#727); myspec removed worktrees inside lib scripts with no project hook point (#726).
- **Key insights**:
  - Both reviewers found gaps in every PR's first commit; cleanup tied to a pause missed the paths that skip it (final milestone, fix/stop, resume).
  - `ok "desc $(cat log)" $?` reads `$?` from the substitution: the check always passes. A mutation check found 4 such checks.
  - bash 5.2 patsub_replacement: `${v//pat/$rep}` turns `%q`'s `\&` into the match, so a path with `&` ran as code; quoting `"$rep"` is not portable to 3.2. Split with `%%`/`#` instead.
  - shellcheck 0.12 in pre-commit flags SC2337 on old lines of any staged file.

## Extraction Candidates
<!-- Fill on /myspec:session-complete -->

## Files touched
<!-- Appended by mark-code-changed.sh; this is how a skill recognises its own session -->
- `.claude/worktrees/fix-684/lib/tests/setup-doctor.test.sh`
- `.claude/worktrees/fix-684/lib/setup-doctor.mjs`
- `.claude/worktrees/fix-684/lib/setup-doctor.mjs` (subagent a3a11c6607a33659e, general-purpose)
- `.claude/worktrees/ci-bash32/lib/tests/old-bash.sh`
- `.claude/worktrees/fix-685/scripts/tests/workflow-implement-phase.test.mjs`
- `.claude/worktrees/fix-685/workflows/implement-phase.js`
- `src/math.js`
- `test/math.test.mjs`
- `.claude/worktrees/fix-600/lib/tests/git-state.test.sh`
- `.claude/worktrees/fix-600/lib/git-state.sh`
- `src/wip.js`
- `.claude/worktrees/fix-603/lib/tests/promote-to-worktree.test.sh`
- `.claude/worktrees/fix-603/lib/promote-to-worktree.sh`
- `.claude/worktrees/fix-603/app.js` (subagent ae97436750fae6802, general-purpose)
- `.claude/worktrees/fix-603/newfile.js` (subagent ae97436750fae6802, general-purpose)
- `.claude/worktrees/fix-603/lib.js` (subagent ae97436750fae6802, general-purpose)
- `.claude/worktrees/fix-706/lib/git-state.sh`
- `.claude/worktrees/fix-706/lib/tests/git-state.test.sh`
- `.claude/worktrees/fix-706/lib/git-state.sh` (subagent ace52e04875e23495, general-purpose)
- `.claude/worktrees/fix-710/lib/tests/promote-to-worktree.test.sh`
- `.claude/worktrees/fix-710/lib/promote-to-worktree.sh`
- `.claude/worktrees/fix-726/lib/tests/worktree-before-remove.test.sh`
- `.claude/worktrees/fix-726/lib/tests/branch-cleanup.test.sh`
- `.claude/worktrees/fix-726/lib/tests/task-worktree.test.sh`
- `.claude/worktrees/fix-726/lib/worktree-before-remove.sh`
- `.claude/worktrees/fix-726/lib/branch-cleanup.sh`
- `.claude/worktrees/fix-726/lib/task-worktree.sh`
- `.claude/worktrees/fix-726/lib/worktree-before-remove.sh` (subagent a20b42e977c196423, general-purpose)
- `.claude/worktrees/fix-726/lib/housekeep.sh`
