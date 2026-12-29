---
id: P001
type: procedural
hook: "shared main checkout, branch switch, merge, push, parallel sessions"
polarity: negative
feature: ""
created: 2026-09-29
validated: 2026-12-04
validation_count: 1
triggers: [git switch, git merge, git push, worktree, shared checkout, wrong branch]
not_for: [read-only git commands, release tagging (P006)]
related: [P002, P003, P006]
---

# Do branch work in your own worktree, never in the shared checkout

## Procedure (Do This)
1. `git worktree add <path> -b <branch> origin/main` (scratchpad or `.claude/worktrees/`).
2. Run every git command there, or with `git -C <path>`.
3. **Verify**: `git -C <path> branch --show-current` before each push.

## Why This Works
Several sessions run on this repo at once. Any of them can switch the main checkout between two of your commands.

## What Fails (Reference Only)
- ✗ `git merge origin/main && git push` in the main checkout → 2026-09-29 the push meant for PR #144 landed on another session's branch (4063a52).

## Verification
- [ ] `git worktree list` shows your branch in its own path
