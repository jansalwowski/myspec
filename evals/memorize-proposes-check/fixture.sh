#!/usr/bin/env bash
# Billing app with empty memory indexes and ruff as its linter (#807).
set -euo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/../_fixtures/lib.sh"
myspec_init
copy_tree project-billing
copy_tree session-clock-repeat
rm -r .claude/state
git_commit_all "chore: billing app"
