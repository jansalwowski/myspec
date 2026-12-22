#!/usr/bin/env bash
# The spec is committed on main; the approved plan is uncommitted.
set -euo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/../_fixtures/lib.sh"
myspec_init billing-app "Invoicing web app for small businesses" "Python 3.12, Flask, PostgreSQL"
copy_tree project-due-dates
register_feature invoice-due-dates draft
git_commit_all "feat(invoice-due-dates): add spec and dependencies"
git checkout -q main
cp -R "$(dirname "${BASH_SOURCE[0]}")/../feature-implement-dispatch/workspace/." .
