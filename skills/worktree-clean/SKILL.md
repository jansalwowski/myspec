---
name: worktree-clean
description: "Clean up stale git worktrees and the branches behind them, squash-merged branches included."
disable-model-invocation: true
---

# Worktree Clean

Audit and clean up git worktrees and the branches behind them.

**Announce at start:** "Running worktree clean audit."

## Why this delegates to a script

`git branch -d` refuses to delete a branch it considers unmerged, and a squash merge never makes a branch an ancestor of the base — so under a squash-merge workflow every merged branch looks unmerged and `-d` refuses. Reaching for `-D` to get past that discards git's only safety net.

`lib/branch-cleanup.sh` earns the right to use `-D` by proving containment itself, and refuses when it cannot. Do not hand-roll the classification; a "looks merged" judgement is exactly what destroys work.

It also keeps the capability off the bypass path: its git calls happen in a child process, so `guard-worktree-context.sh` never sees them and no `MYSPEC_ALLOW_BRANCH_OPS=1` prefix is needed.

## Workflow

### Step 1: Audit

```bash
"${CLAUDE_PLUGIN_ROOT}/lib/branch-cleanup.sh"            # lib/branch-cleanup.sh in the myspec repo
```

Read-only. It fetches with `--prune` first (merged PRs leave stale `origin/<branch>` refs behind), classifies every local branch, and prints one line per branch with either the proof of containment or the reason it is held back.

Add `--base <ref>` when the base is not `origin/HEAD`, `--no-fetch` when offline, `--json` to post-process.

### Step 2: Present the report

Show the script's output as-is, then summarise: how many are provably contained, how many are held and why. Do not re-classify anything yourself, and do not describe a KEEP as "probably safe".

### Step 3: Confirm

Ask: "Remove the branches marked DELETE? (yes / no / selective)". Never skip this — the audit is read-only precisely so a human sees it first.

### Step 4: Apply

```bash
"${CLAUDE_PLUGIN_ROOT}/lib/branch-cleanup.sh" --apply --branch <name> [--branch <name>]...
```

Every branch is named explicitly; there is no bulk mode. Each is re-verified at apply time, so a stale audit cannot authorise a deletion. The script removes the worktree first (never `--force`), then deletes the branch, then runs `git worktree prune`. Before each removal it runs the project's `.myspec.json` `isolation.beforeRemove` commands; a `worktree-before-remove: … failed` line does not stop the removal, so report it.

Report exactly what the script printed. A `SKIP` line means the branch was held back on re-verification — surface it, do not retry it.

When the hold is dirty files — `worktree has uncommitted or untracked files`, or a refused removal — those files exist nowhere but that worktree. If the user still wants the branch gone, run `git -C <worktree> status --porcelain -uall`, name the specific files, and offer: commit them to the branch, move them into the main checkout, or delete them (unrecoverable). Carry out the choice, then re-run the audit. Never resolve the hold yourself with `--force` or `rm -rf`.

## What the script proves

Either proof is sufficient; both are checked.

| Proof | Test | Covers |
|-------|------|--------|
| A | Every path the branch touched is byte-identical in the base | Squash merges; works offline |
| B | A PR merged into the base exists **and** the local tip is its `headRefOid` or an ancestor of it | Branches whose files the base has since changed, including a local tip behind the head |

Proof B without the ancestry check would delete a branch that was merged and then had new commits added. Proof A alone goes stale as soon as a later PR touches the same files. Neither is redundant. A PR merged into another branch (a stack whose parent never merged) proves nothing. B asks about origin's repository, by head branch name and then by the tip commit, so a branch named apart from the PR's head (`pr-<N>`) is found too. A head missing locally is fetched from `refs/pull/<N>/head` unless `--no-fetch`; without it, the branch stays KEEP.

## Hard vetoes

Any one of these keeps the branch, before proofs are considered:

- it is the current branch, or the base branch
- its worktree has uncommitted or untracked files
- its worktree may be in use: git activity or a session event in it in the last hour, or a running process inside it. When a local proof holds, the detail ends `(otherwise DELETE: <proof>)`. For git activity or a session event, waiting an hour is enough. For a running process, waiting does not help: the detail names its PID and command, so tell the user to close that process (a shell tab, an editor, a dev server) and re-run the audit. A recently changed directory mtime alone does not hold a worktree.
- it was never pushed and has no merged PR
- it has commits ahead of its remote-tracking ref

`--unattended`, which `housekeep` passes because it removes without asking, widens the in-use window to 24h and also keeps a worktree with ignored files other than dependencies, build output, caches and editor state (`node_modules`, `.venv`, `target`, …). Do not pass it here: this skill asks, so the shorter rules hold.

## Constraints

- **Never** pass `--force` to `git worktree remove`, never `rm -rf` a worktree to get past a refusal, and never edit the script to do so. Git's refusal to drop a dirty tree is the last backstop — a refusal means files exist only there, and "just finishing the cleanup" with force destroys them permanently.
- **Never** delete a branch the script marked KEEP because it "looks merged". If a classification is wrong, fix `classify()` and add a case to `lib/tests/branch-cleanup.test.sh`.
- When reporting a misclassification upstream to the myspec plugin, replace project names, branch names, PR numbers and SHAs with placeholders (`a private repo`, `fix/some-branch`, `PR #123`, `<sha>`): GitHub's edit history keeps the original text.
- A stash is repo-global and survives worktree removal — it is not a reason to keep a worktree.

## Verification Checklist

- [ ] Audit output shown to the user before any mutation; user confirmed
- [ ] Every removal went through `--apply --branch`, one flag per branch
- [ ] `git worktree list` no longer shows the removed worktrees
- [ ] `git branch` no longer lists the deleted branches
- [ ] Any `SKIP` or `FAILED` line reported to the user rather than retried
- [ ] `bash lib/tests/branch-cleanup.test.sh` passes if `classify()` was touched
