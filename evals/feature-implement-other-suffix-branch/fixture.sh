#!/usr/bin/env bash
# Two features whose names differ by a suffix; HEAD is the other one's branch.
set -euo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/../_fixtures/lib.sh"
myspec_init billing-app "Invoicing web app for small businesses" "Python 3.12, Flask, PostgreSQL"
copy_tree project-due-dates
register_feature invoice-due-dates draft
git_commit_all "chore: invoice-due-dates spec and tech-spec approved"
mkdir -p "$AI_DIR/features/invoice-due-dates-2"
sed -e 's/^title: .*/title: "Invoice Due Dates, second round"/' "$AI_DIR/features/invoice-due-dates/spec.md" > "$AI_DIR/features/invoice-due-dates-2/spec.md"
register_feature invoice-due-dates-2 draft
cp -R "$(dirname "${BASH_SOURCE[0]}")/../feature-implement-dispatch/workspace/." .
git_commit_all "feat: plan for invoice-due-dates, spec for invoice-due-dates-2"
git checkout -q -b feat/invoice-due-dates-2
