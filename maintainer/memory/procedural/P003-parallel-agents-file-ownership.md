---
id: P003
type: procedural
hook: "parallel subagents, worktrees, merge conflicts, file ownership, stacked branches"
polarity: positive
feature: ""
created: 2026-09-27
validated: 2026-12-04
validation_count: 1
triggers: [parallel agents, fan out, subagent worktrees, add/add conflict]
not_for: [single-agent work]
related: [P001, P002, P004]
---

# Partition parallel agents by the files they own

## Procedure (Do This)
1. Group issues by the files they touch; one agent per group.
2. In each prompt, name the files other agents own ("do not touch X") and ask for distinct new-file names and scratch file names.
3. Work that needs an unmerged PR: branch from that PR's branch, open with `--base <parent-branch>`.
4. A pre-existing defect found mid-review goes in the PR that already covers that area.
5. **Verify**: no two prompts list the same file as owned.

## Why This Works
Every conflict in the 2026-09-27 run (PRs #99-#111) came from two agents owning one file. Hot files: `skills/feature-implement/SKILL.md`, `skills/feature-complete/SKILL.md`, `hooks/verify-before-stop.sh`.

## What Fails (Reference Only)
- ✗ Two PRs each add `hooks/tests/verify-before-stop.test.sh` → add/add conflict.
- ✗ A prompt lists only JS extensions → the agent ships exactly that (#89, see maintainer/conventions.md "Stack-agnostic content").

## Verification
- [ ] Each branch's diff touches only its owned files
