---
id: P009
type: procedural
hook: "gh pr merge match-head-commit error, gh pr edit fails, PR body update, merge in this repo"
polarity: positive
feature: ""
created: 2026-12-07
validated: 2026-12-29
validation_count: 2
triggers: [gh pr merge, match-head-commit, GraphQL error, gh pr edit, PR body]
not_for: [stacked PR order (P004), release tagging (P006)]
related: [P004]
---

# Merge and edit PRs with the full SHA and gh api

## Procedure (Do This)
1. Get the head SHA in full: `sha=$(git rev-parse HEAD)` in the PR's worktree.
2. Merge with `gh pr merge <n> --merge --match-head-commit "$sha"`.
3. To change a PR body, write it to a file and run `gh api -X PATCH repos/<owner>/<repo>/pulls/<n> -F body=@<file>`.

## Why This Works
`--match-head-commit` goes to GitHub's GraphQL API, which rejected a short SHA in this session. `gh pr edit` fails because the token lacks the `read:org` scope that its GraphQL query needs; the REST PATCH call works without it.

## What Fails (Reference Only)
- ✗ A short SHA in `--match-head-commit`: GraphQL error, nothing merged.
- ✗ `gh pr edit --body-file`: fails with this repo's token.

## Verification
- [ ] `gh pr view <n> --json state` prints MERGED
