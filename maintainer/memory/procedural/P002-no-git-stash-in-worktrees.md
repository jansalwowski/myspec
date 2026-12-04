---
id: P002
type: procedural
hook: "git stash shared across worktrees, revert check, fails-with-fix-reverted"
polarity: negative
feature: ""
created: 2026-10-06
validated: 2026-12-04
validation_count: 1
triggers: [git stash, stash pop, revert check, test fails with fix reverted]
not_for: [single-session clones with no worktrees]
related: [P001, P003]
---

# No git stash for revert checks; use a patch file

## Procedure (Do This)
1. `git diff -- <files> > $SCRATCH/fix.patch`
2. `git checkout -- <files>`, run the test, expect it to fail.
3. `git apply $SCRATCH/fix.patch`, run it again.
4. **Verify**: `git diff --stat` matches the patch.

## Why This Works
The stash list belongs to the repo, not the worktree: `stash@{0}` is whoever pushed last.

## What Fails (Reference Only)
- ✗ `git stash && test && git stash pop` → 2026-10-06 three sessions stashed within 9 s; pops swapped fixes between worktrees. Recovery: `git fsck --unreachable` ("WIP on <branch>").

## Verification
- [ ] `git stash list` is unchanged by your session
