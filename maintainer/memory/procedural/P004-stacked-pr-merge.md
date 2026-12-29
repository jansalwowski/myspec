---
id: P004
type: procedural
hook: "stacked PRs, merge order, retarget base, delete-branch closed child"
polarity: negative
feature: ""
created: 2026-10-04
validated: 2026-12-04
validation_count: 1
triggers: [stacked PR, gh pr merge, delete-branch, retarget, child PR closed]
anchors: [{file: "maintainer/conventions.md", pattern: "^## Stacked PRs"}]
not_for: [single PRs based on main]
related: [P005, P003, P009]
---

# Retarget every child before merging the parent

## Procedure (Do This)
1. `gh api -X PATCH repos/<owner>/<repo>/pulls/<child> -f base=main` for every child (`gh pr edit --base` fails with this repo's token).
2. Merge the parent. The repo deletes its branch on merge (`delete_branch_on_merge`, on since 2026-12-29), so leaving out `--delete-branch` no longer keeps it.
3. **Verify**: child `mergeStateStatus` is `CLEAN` and its base is main.

## Why This Works
GitHub does not reliably retarget a child when its base branch goes away.

## What Fails (Reference Only)
- ✗ `gh pr merge --delete-branch` on the parent → 2026-10-04 GitHub closed child #253; it could not reopen until the branch was recreated at the merged sha.
- ✗ Merge parent into v3, then children into the parent's stale branch → 2026-10-05 #272/#273 never reached v3 (recovered in #278).

## Other case: a stack that lands as one
When the user wants the whole stack in one merge: merge each child into its parent branch, top down, then merge the bottom PR once. Never mix this with step 2.

## Verification
- [ ] `gh pr view <child> --json baseRefName,state` → main, OPEN
