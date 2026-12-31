---
id: P003
type: procedural
hook: "parallel subagents, worktrees, merge conflicts, file ownership, stacked branches, EnterWorktree while background agents run, subagent Bash refused, message to a running agent"
polarity: positive
feature: ""
created: 2026-09-27
validated: 2026-12-31
validation_count: 2
triggers: [parallel agents, fan out, subagent worktrees, add/add conflict, "This session is isolated in the worktree", "This call has not run, because a message for you came first"]
not_for: [single-agent work]
related: [P001, P002, P004]
---

# Partition parallel agents by the files they own

## Procedure (Do This)
1. Group issues by the files they touch; one agent per group.
2. In each prompt, name the files other agents own ("do not touch X") and ask for distinct new-file names and scratch file names.
3. Work that needs an unmerged PR: branch from that PR's branch, open with `--base <parent-branch>`.
4. A pre-existing defect found mid-review goes in the PR that already covers that area.
5. Enter the worktree before you start background agents, or wait until they are done. An agent that edits gets `isolation: "worktree"`.
6. Put every known fact in the first prompt. For scratch work, tell the agent to use absolute paths or `mkdir -p <dir> && cd <dir> || exit 1`.
7. **Verify**: no two prompts list the same file as owned.

## Why This Works
Every conflict in the 2026-09-27 run (PRs #99-#111) came from two agents owning one file. Hot files: `skills/feature-implement/SKILL.md`, `skills/feature-complete/SKILL.md`, `hooks/verify-before-stop.sh`.

## What Fails (Reference Only)
- ✗ EnterWorktree while 5 agents ran in the main checkout (2026-12-31) → Claude Code refused 17 of their Bash calls in about 2 minutes, until ExitWorktree. A leading `cd` did not help. The 3 agents with `isolation: "worktree"` had no refusal.
- ✗ A message to a running agent → its queued calls do not run, and it has to make them again.
- ✗ `mkdir -p X; cd X; echo a > f` in the main checkout → the isolation hook blocks it, because a failed `cd` would write to the checkout (#919). 4 agents each met this once.
- ✗ Two PRs each add `hooks/tests/verify-before-stop.test.sh` → add/add conflict.
- ✗ A prompt lists only JS extensions → the agent ships exactly that (#89, see maintainer/conventions.md "Stack-agnostic content").

## Verification
- [ ] Each branch's diff touches only its owned files
