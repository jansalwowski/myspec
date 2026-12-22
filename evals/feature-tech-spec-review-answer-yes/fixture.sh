#!/usr/bin/env bash
# An approved invoice-due-dates spec and no tech-spec, as in
# feature-tech-spec-contract. The earlier answer is in the prompt.
set -euo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/../_fixtures/lib.sh"
myspec_init billing-app "Invoicing web app for small businesses" "Python 3.12, Flask, PostgreSQL"
copy_tree project-due-dates
rm "$AI_DIR/features/invoice-due-dates/tech-spec.md"
register_feature invoice-due-dates draft
git_commit_all "chore: invoice-due-dates spec approved"
