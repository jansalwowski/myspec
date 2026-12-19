#!/usr/bin/env bash
# Python billing app with an approved spec for invoice-due-dates and no
# tech-spec yet: feature-tech-spec writes the one feature-tech-spec-review,
# feature-plan and feature-implement read (#719). The spec has 5 REQ IDs;
# REQ-004 and REQ-005 are restated by no acceptance criterion.
set -euo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/../_fixtures/lib.sh"
myspec_init billing-app "Invoicing web app for small businesses" "Python 3.12, Flask, PostgreSQL"
copy_tree project-due-dates
rm "$AI_DIR/features/invoice-due-dates/tech-spec.md"
register_feature invoice-due-dates draft
git_commit_all "chore: invoice-due-dates spec approved"
