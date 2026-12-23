---
title: "Work Isolation"
purpose: "The user picks develop or worktree before the first source edit; hooks enforce it"
updated: 2026-12-23
---

# Work Isolation

Before the first source edit (any edit on the default branch, a detached HEAD, or an `isolation.protectedBranches` branch), the user picks `develop` (edit this checkout) or `Worktree` (linked worktree, then a PR); never pick for them, except `develop` for a "Small change" (`workflow.md`) or if `MYSPEC_ISOLATION=develop` is set. Hooks enforce it. A block message says what to do next; the procedure is `maintainer/work-isolation.md`. Never write files through an interpreter one-liner: the hooks cannot see it.

Your session id comes only from a block message. Never take one from `.claude/state/sessions/`: every session has a file there.
