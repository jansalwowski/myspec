# The `--pr` flag

`--pr` is the user's approval, given in advance, to push one feature branch and open one pull request for it. `/myspec:playbook run` and `/myspec:feature-complete` take it.

- It comes from the user's own words, typed on the command or quoted in the task of a subagent. An agent, autopilot or a playbook's text never adds it. In a playbook run only the printed `pr: true` counts.
- It covers no merge, no force push, no deploy, and no push of any other branch.
- Without it, a push and a pull request stop and ask. The user's answer to that question, or to a gate that asks it ("Open the PR?"), approves that one pull request too.

## Before you push

Check each line. When one does not hold, open nothing and ask as you would without the flag:

1. HEAD is on a branch made for this work: not detached, not the default branch ([git-helpers.md](git-helpers.md)), and matching no `isolation.protectedBranches` pattern in `.myspec.json`. When `git rev-parse --verify origin/HEAD` fails, the default branch is a guess, so ask.
2. The branch has commits the default branch does not have, and the work is committed. An uncommitted develop-mode diff is not.
3. An `origin` remote exists.
4. The work is finished: the checks pass, no doc of the work is in draft, and its plan has no open task.
