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

Put the draft message in the question that asks where to commit, so one answer
covers both; the user edits it through "Other". When no question is asked, print
the message with the commit line below. Never commit silently.

## Ask where once

Where a feature's work goes is one decision, normally made at feature-spec
Step 7. Ask nothing and say it in one line ("Committing to `feat/{name}`, this
feature's branch: {message}") when one of these holds:

1. HEAD is exactly `feat/{name}`. This holds in any session. A suffixed name
   such as `feat/{name}-2` can belong to another feature, so it counts only
   under rule 2.
2. The user chose the current branch for this feature earlier in this session,
   in a commit question, at the isolation prompt or in their own words, and HEAD
   has not changed since.
3. The user chose this feature's worktree earlier in this session: work in the
   `worktree:` path `git-state.sh` prints, also when the session's own HEAD is
   another branch.

Otherwise ask. A detached HEAD is never decided: commits there belong to no
branch. "Leave uncommitted" is not a choice of branch. A choice to commit
on the default, `$INTEGRATION` or a protected branch covers the feature's
documents only: feature-implement still asks before code goes there.

## Isolation answer

For feature-implement Step 0. `git-state.sh` prints `isolation: none` in a
myspec project's main checkout when the session has no develop-or-worktree
answer. The isolation hook then blocks the first implementer's edit there, and
a subagent cannot ask, so the dispatch is lost. Before the first dispatch:

1. Ask the flow question even when the branch is already decided, unless the
   user said in their own words where to work: here or on the current branch,
   or in a worktree. It is the one question: Current branch means this
   checkout.
2. When the code stays in the main checkout (Current branch, Main branch, or
   the user's words), record it:
   `"<plugin lib>/set-isolation.sh" --this-session develop "feature-implement on {HEAD}" --this-branch`.
   The script reads the session id from `CLAUDE_CODE_SESSION_ID`, so no id is
   typed. The record covers this branch only: git-state then prints
   `isolation: branch`, the hook asks nothing more on this branch, and asks
   again once the main checkout is on another one. Each task still commits on
   this branch: the user chose it for the feature. When the script refuses,
   show its message and ask the user.

A worktree needs no record: the hook does not gate a linked worktree's files.

`isolation: worktree` in the main checkout means the session chose a
worktree, and the hook blocks every edit here. Never dispatch into the main
checkout then: work in the feature's worktree when git-state prints one, else
ask.

## Develop mode

A session that answered `develop` at the isolation prompt (procedure:
`${aiDir}/work-isolation.md`; in the main checkout `git-state.sh` prints
`isolation: develop`. A `develop` the agent recorded itself for a small
change is no answer, and neither is `isolation: branch`, the answer
feature-implement Step 0 records for the branch the user chose) keeps the main checkout on its branch: the guard
blocks `git switch`, `git checkout -b` and every other branch mutation there,
and the procedure says not to commit. The pipeline follows one path in such a
session:

1. **feature-spec Step 7 and feature-plan Step 6** ask nothing and commit
   nothing. They print one line naming the files left uncommitted and say they
   move to a branch at `/myspec:feature-implement` Step 0. Never offer "New
   branch", "Check out" or "Commit to {HEAD}" there.
2. **feature-implement Step 0** asks no flow question. It applies when this
   session answered `develop`, and also when any session finds the
   feature's spec or plan uncommitted on a detached HEAD, the default branch,
   `$INTEGRATION` or an `isolation.protectedBranches` branch: that is what a
   develop session leaves behind, and the answer is stored per session. It
   also applies whenever init's setup is still unclaimed: `.myspec.json` is
   untracked in the main checkout and `git log --branches -1 -- .myspec.json`
   prints nothing. Init left the setup for this step, and only a promotion
   carries it to a branch.
   - `git-state.sh {name}` already prints the feature's worktree (an earlier
     run promoted it): continue there, as the Worktree option does. If the
     feature's files are still uncommitted in the main checkout (an earlier
     `--append` failed), first promote them as below, with `--append`.
   - When init's setup is unclaimed (above), promote it first, as its own
     commit on the new branch. `--keep-tree` leaves the working copies in the
     main checkout, so its hooks, rules and `.gitignore` stay in force:

     ```bash
     "<plugin lib>/promote-to-worktree.sh" --branch feat/{name} --base {HEAD} --no-pr --keep-tree \
       --title "chore: set up myspec" --only .myspec.json --only .gitignore \
       --only ${aiDir}/ --only ':(exclude)${aiDir}/features/*/' --only .claude/rules/ \
       --only .claude/verification.json --only AGENTS.md --only CLAUDE.md [--only <topology file>]
     ```

     Leave out `.gitignore`, `AGENTS.md` or `CLAUDE.md` when the file is
     tracked and its diff holds edits that init did not make, and say so:
     the promotion takes whole files. It carries `${aiDir}/features/index.yaml`
     too, and the copy stays here. Then promote the feature as below,
     without the `index.yaml` path,
     adding `--append`, so it lands as a second commit on the same branch.
   - Move the feature's uncommitted files to `feat/{name}` in one
     call, from the main checkout, with `--base` set to the current branch
     (on a detached HEAD, ask the user which branch to use):

     ```bash
     "<plugin lib>/promote-to-worktree.sh" --branch feat/{name} --base {HEAD} --no-pr \
       --title "feat({name}): add spec, tech-spec, and implementation plan" \
       --only ${aiDir}/features/{name}/ --only ${aiDir}/features/index.yaml
     ```

     It commits them on a new branch in a fresh worktree, pushes the branch
     without a PR (no `origin` remote: it stays local), and removes them from the main checkout. Other uncommitted
     files stay where they are: do not ask the user to commit or stash them.
     The main checkout keeps its branch, so this is what develop mode allows,
     not a departure from it. Do not skip it: implementation commits after
     every task, and develop mode forbids commits in the main checkout.
     Implementation then runs in the worktree path it prints.
   - Before promoting, run `git diff -- ${aiDir}/features/index.yaml` (read the file when it is untracked). When it also
     changes another feature's entry, leave out that `--only` path: promote
     would move the other entry to this branch and remove it here. Add this
     feature's entry in the new worktree, commit it there, and remove it
     from the main checkout's copy.
   - When the script refuses, for example because the current branch has
     commits that origin does not have, show its message and ask the user.
3. **feature-complete** opens the PR from that branch (options 1 to 4).
   Option 5 is for work that never reached feature-implement and is still an
   uncommitted diff in the main checkout. When Step 0 promoted init's setup
   with `--keep-tree`, the main checkout still holds those copies: tell the
   user to delete them once the branch is merged, before pulling, or the
   pull refuses to overwrite them, and list them.

## Recommendation rules for the flow prompt

When asking "where should this go?", compute which option to mark
`(Recommended)` based on detected state:

- [Develop mode](#develop-mode) applies → no prompt; follow
  that section
- HEAD == default branch → recommend "new feature branch"; in the main checkout that is the worktree route ([below](#main-checkout))
- HEAD is already a feature branch and clean → recommend "commit to {HEAD}"
- A worktree for this feature exists → recommend that worktree
- Plan has `[parallel:*]` groups and no worktree yet → recommend "worktree"
- Working tree dirty → require resolve (commit/stash) before any branch switch

## Main checkout

The worktree guard blocks `git switch`, `git checkout -b`, `git checkout <branch>` and every other branch switch in the main checkout, in every session (#706). `git-state.sh` prints `checkout: main` there. In the main checkout, never offer an option that switches branch: "New branch `feat/{name}`", "Check out `feat/{name}`", or "Main branch" when HEAD is another branch. Offer "Worktree `feat/{name}`" in place of the first two, recommended where the rules above recommend a new branch. The promotion below pushes `feat/{name}` to `origin` without opening a PR, or keeps it local when there is no `origin` remote: say which in the option. On that choice:

1. Pass the commit message from the question as `--title`.
2. Move the feature's uncommitted files with the feature promote command of [Develop mode](#develop-mode) item 2, with the same `index.yaml` check. The main checkout keeps its branch.
3. When `git-state.sh` printed `branch: exists`: with a `worktree:` path, add `--append` (that worktree must be clean); without one, run `git worktree add <worktree root>/feat-{name} feat/{name}` first (the root: `isolation.worktreeRoot`, default `.claude/worktrees`), then `--append`. Or offer a numeric suffix (`feat/{name}-2`).
4. When the script refuses (for example, local `{HEAD}` is ahead of `origin`), show its message and ask the user.
5. Continue the work in the worktree path it prints.

This route is for feature-spec and feature-plan, which have files to commit. feature-implement Step 0 keeps its own Worktree row: its files are committed by then, or moved by [Develop mode](#develop-mode) item 2.

Elsewhere (`checkout: linked` or `submodule`), switching is allowed: offer "New branch" as the skill describes.
