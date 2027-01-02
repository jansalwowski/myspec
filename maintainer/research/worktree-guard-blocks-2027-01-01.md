---
title: "Worktree guard: how many recorded blocks were right? (#981)"
created: 2027-01-01
---

# Worktree guard: how many recorded blocks were right?

#981 wants `hooks/guard-worktree-context.sh` to block only what it can know for certain, and to report the rest afterwards. It asks for a measurement first: if most recorded blocks were right, the guard stays as it is.

**Answer:** most were not right. 75 of 279 blocks were right (27%), 204 were false alarms. This supports #981.

## Method

- Input: 4,835 local transcripts, subagents included, mostly from December 2026. Every Bash call that this guard blocked, each one once: 279 calls in 180 transcripts.
- **Right:** the command would have done what the rule forbids, in the main checkout of a project. This also counts when the harm is small, for example `git pull --ff-only`.
- **False alarm:** the command worked somewhere else (a scratch folder, a linked worktree, a throwaway clone), or Git refuses the same thing itself.
- The verdicts were made by reading each command, one reader, no second opinion. Long commands were read in part, and unclear ones in full. `friction-scan` was not used: it reports per session, so a script collected the blocks.
- Every command was then given to three versions of the guard in a copy of the project: v3.11.1, v3.16.1 and v3.23.0. Nothing was executed.

## Result

| What was blocked | Right | False alarm |
|---|---|---|
| A write through Bash | 21 | 108 |
| A branch change or a pull | 46 | 23 |
| Deleting a branch | 0 | 53 |
| Build, install, push or prune in the main checkout | 8 | 11 |
| A path that the guard could not resolve | 0 | 9 |
| **All** | **75** | **204** |

- **Without myspec's own development** the picture is the same: in other projects 35 of 110 blocks were right (32%).
- **28 of the 75 right blocks** only brought the main checkout up to date with its own remote branch.
- **Newer versions changed little.** 250 of the 279 blocks can be repeated with at least one version. v3.23.0 still blocks 170 of the 181 repeated false alarms and 63 of the 69 repeated right ones.

## Where the false alarms come from

1. **Writes, 108.** Mostly `mkdir -p "$D"; cd "$D"` and then a relative path. The guard judges the path from the folder before the `cd`, in case the `cd` fails. This is a decision, not a bug, and the message says so since a later version. In practice the `cd` was meant to work, and the next call was usually the same command with absolute paths.
2. **Deleting a branch, 53.** The guard blocks `git branch -D` for a branch that a worktree has checked out, or for a name in a variable. Git refuses the first case itself: `cannot delete branch 'feat' used by worktree at …` (checked with Git 2.56.1). Almost all of these commands removed the worktree first and then its branch, which is the right order.
3. **Branch changes, 23.** Nearly all in a worktree that the same command had just created, or in a throwaway clone. A few are `git checkout -- <file>`, which changes no branch.

## What this means for #981

| Step | Recommendation |
|---|---|
| Keep the block on branch changes in the main checkout | Yes. It has the best rate, 46 of 69, and protects the most |
| Remove the checks that predict a folder or a write target | Yes, in v4. They gave 128 false alarms and 29 right blocks. Those 29 would be reported after they happened |
| The checks on `git branch -d` and `-D` | Can go before v4, as their own issue. In 53 blocks they protected nothing that Git does not protect |
| `git pull --ff-only` on the main checkout | A question for the maintainer: 28 right blocks, little harm |

## Limits

- One person's sessions. 169 of the 279 blocks come from work on myspec itself or from test projects for it, where scratch folders are common.
- Only blocks are visible. The count says nothing about commands that the guard made an agent avoid from the start.
- A false alarm costs one more call, a missed write in the wrong checkout can cost more. The numbers count both as one.
- The copies for the repeat had no scratch folders from before, so some commands met a folder that existed in the real session.
