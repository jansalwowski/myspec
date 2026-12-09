#!/usr/bin/env bash
# An approved 2-phase plan whose phases share no dependency, interface or
# file (Phase 1: due_dates.py, Phase 2: overdue.py), nothing implemented yet.
# One half of the auto_parallel_phases pair (#592): this case keeps the key
# `true`; feature-implement-parallel-phases-off runs this script with
# AUTO_PARALLEL_PHASES=false. Same plan, same prompt, so the two arms differ
# only in whether the phases may run concurrently.
#
# The workspace is a linked worktree of a bare repository kept inside it
# (.repo.git), as in feature-implement-review-loop: implementers can then edit
# and commit without the work-isolation question, and task-worktree.sh puts
# the phase worktrees under the workspace.
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$HERE/../_fixtures/lib.sh"
myspec_init billing-app "Invoicing web app for small businesses" "Python 3.12, Flask, PostgreSQL"
copy_tree project-due-dates
cp -R "$HERE/workspace/." .
register_feature invoice-due-dates in-progress
PLAN=.ai/features/invoice-due-dates/implementation-plan.md
if [ "${AUTO_PARALLEL_PHASES:-true}" = false ]; then
  sed -i.bak 's/^auto_parallel_phases: true$/auto_parallel_phases: false/' "$PLAN"
  rm -f "$PLAN.bak"
fi
git_commit_all "chore: invoice-due-dates spec, tech-spec and plan approved"
git checkout -q -b feat/invoice-due-dates

# Turn the checkout into a linked worktree of a bare repository.
mv .git .repo.git
git --git-dir=.repo.git config core.bare true
printf '%s\n' '.repo.git/' '.claude/worktrees/' >> .repo.git/info/exclude
git --git-dir=.repo.git worktree add -q --force _wt feat/invoice-due-dates
mv _wt/.git .git
rm -rf _wt
git worktree repair >/dev/null 2>&1
