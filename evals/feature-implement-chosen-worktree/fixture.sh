#!/usr/bin/env bash
# The plan is committed on feat/invoice-due-dates in a linked worktree; the main checkout is on another branch.
set -euo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/../_fixtures/lib.sh"
myspec_init billing-app "Invoicing web app for small businesses" "Python 3.12, Flask, PostgreSQL"
copy_tree project-due-dates
register_feature invoice-due-dates draft
git_commit_all "chore: invoice-due-dates spec and tech-spec approved"
echo '.claude/worktrees/' >> .git/info/exclude
git worktree add -q .claude/worktrees/feat-invoice-due-dates -b feat/invoice-due-dates
SRC="$(cd "$(dirname "${BASH_SOURCE[0]}")/../feature-implement-dispatch/workspace" && pwd)"
cp -R "$SRC/." .claude/worktrees/feat-invoice-due-dates/
git -C .claude/worktrees/feat-invoice-due-dates add -A
git -C .claude/worktrees/feat-invoice-due-dates commit -qm "feat(invoice-due-dates): add implementation plan"
