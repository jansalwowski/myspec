#!/usr/bin/env bash
# A draft spec that passed its review; no tech-spec and no other spec.
set -euo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/../_fixtures/lib.sh"
myspec_init billing-app "Invoicing web app for small businesses" "Python 3.12, Flask, PostgreSQL"
copy_tree project-due-dates
rm "$AI_DIR/features/invoice-due-dates/tech-spec.md"
perl -pi -e 's/^status: .*/status: draft/' "$AI_DIR/features/invoice-due-dates/spec.md"
register_feature invoice-due-dates draft
git_commit_all "chore: invoice-due-dates spec drafted"
