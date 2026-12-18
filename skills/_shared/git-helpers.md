# Git Helpers (shared reference)

Reusable git logic referenced by skills that ask about commits, branches, or
worktrees. Not a skill — do not invoke via `Skill`. Read inline when a skill
points to this file.

## One call for every signal

`"<plugin lib>/git-state.sh" [<feature-name>]` prints the default branch, the
current branch and the tree state (with the porcelain lines when dirty), plus,
with a feature name, the `feat-{name}` worktree and whether `feat/{name}`
exists. `<plugin lib>` is the plugin's `lib` directory. When the skill that
sent you here gives the script's resolved path, run it once instead of the
commands below. Otherwise, or when the script cannot run, use the commands
below: never guess the path.

## Detect the default branch

Run this cascade; first one that succeeds is authoritative:

1. `git symbolic-ref --short refs/remotes/origin/HEAD 2>/dev/null | sed 's@^origin/@@'`
2. `git rev-parse --verify --quiet main` → if exit 0, default is `main`
3. `git rev-parse --verify --quiet master` → if exit 0, default is `master`
4. Ask the user which local branch is the trunk

Cache the result for the current turn — don't re-run the cascade per prompt.

## Detect current state (for prompt defaults)

| Signal | Command | Use for |
|--------|---------|---------|
| Current branch | `git rev-parse --abbrev-ref HEAD` | Decide if HEAD is the default branch |
| Working tree clean? | `git status --porcelain` (empty = clean) | Block worktree creation when dirty |
| Existing worktree for {name}? | `git worktree list --porcelain \| grep -F "feat-{name}"` | Recommend "use existing worktree" |
| Branch exists? | `git rev-parse --verify --quiet feat/{name}` | Recommend "checkout existing" vs "create" |

## Conventions

- **Worktree path:** `.claude/worktrees/feat-{feature-name}` (matches `worktree-clean` and `feature-implement`)
- **Feature branch name:** `feat/{feature-name}` (conventional, kebab-case)
- **Commit message:** `feat({feature-name}): {summary}` — conventional commits, matches existing feature-plan rule

## Commit message defaults

| Skill | Suggested default |
|-------|-------------------|
| `feature-spec` | `feat({name}): add spec and dependencies` |
| `feature-plan` | `feat({name}): add implementation plan` |

Always **show the draft and let the user accept-or-edit** before committing.
Do not commit silently.

## Develop mode

A session that answered `develop` at the isolation prompt (procedure:
`${aiDir}/work-isolation.md`) keeps the main checkout on its branch: the guard
blocks `git switch`, `git checkout -b` and every other branch mutation there,
and the procedure says not to commit. The pipeline follows one path in such a
session:

1. **feature-spec Step 7 and feature-plan Step 6** ask nothing and commit
   nothing. They print one line naming the files left uncommitted and say they
   move to a branch at `/myspec:feature-implement` Step 0. Never offer "New
   branch", "Check out" or "Commit to {HEAD}" there.
2. **feature-implement Step 0** moves the feature's uncommitted files to
   `feat/{name}` in one call, from the main checkout:

   ```bash
   "<plugin lib>/promote-to-worktree.sh" --branch feat/{name} --no-pr \
     --title "feat({name}): add spec, tech-spec, and implementation plan" \
     --only ${aiDir}/features/{name}/ --only ${aiDir}/features/index.yaml
   ```

   It commits them on a new branch in a fresh worktree, pushes the branch
   without a PR, and removes them from the main checkout. The main checkout
   keeps its branch, so this is what develop mode allows, not a departure from
   it. Do not skip it: implementation commits after every task, and develop
   mode forbids commits in the main checkout. Implementation then runs in the
   worktree path it prints, as in the Worktree option. When the
   feature's files are already committed, it prints "nothing to promote":
   create the worktree with the Worktree option instead.
3. **feature-complete** opens the PR from that branch (options 1 to 4).
   Option 5 is for work that never reached feature-implement and is still an
   uncommitted diff in the main checkout.

## Recommendation rules for the flow prompt

When asking "where should this go?", compute which option to mark
`(Recommended)` based on detected state:

- The session answered `develop` at the isolation prompt → no prompt; follow
  [Develop mode](#develop-mode)
- HEAD == default branch → recommend "new feature branch"
- HEAD is already a feature branch and clean → recommend "commit to {HEAD}"
- A worktree for this feature exists → recommend that worktree
- Plan has `[parallel:*]` groups and no worktree yet → recommend "worktree"
- Working tree dirty → require resolve (commit/stash) before any branch switch
