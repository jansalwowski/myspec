#!/usr/bin/env bash
# The spec files are uncommitted on the feature's own branch.
set -euo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/../_fixtures/lib.sh"
myspec_init billing-app "Invoicing web app for small businesses" "Python 3.12, Flask, PostgreSQL"
git_commit_all "chore: billing app"
git checkout -q -b feat/invoice-due-dates
copy_tree project-due-dates
rm "$AI_DIR/features/invoice-due-dates/tech-spec.md"
git add app tests pyproject.toml .claude && git commit -qm "feat: invoices"
register_feature invoice-due-dates draft
