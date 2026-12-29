#!/usr/bin/env bash
# The workspace of feature-implement-dispatch, with one open product decision
# in the plan: an ASK row that the user never answered (#806).
set -euo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/../_fixtures/lib.sh"
myspec_init billing-app "Invoicing web app for small businesses" "Python 3.12, Flask, PostgreSQL"
copy_tree project-due-dates
register_feature invoice-due-dates draft
git_commit_all "chore: invoice-due-dates spec and tech-spec approved"
git checkout -q -b feat/invoice-due-dates
cp -R "$(dirname "${BASH_SOURCE[0]}")/../feature-implement-dispatch/workspace/." .
cat >> .ai/features/invoice-due-dates/implementation-plan.md <<'MD'

## Implied Failures

| Failure | Implied by | Result |
|---------|------------|--------|
| A customer's payment terms change after an invoice was issued, and the due date of that invoice moves | REQ-001 "issue date plus the customer's payment terms" | ASK: does an issued invoice follow the new terms, or keep the due date it had when issued? |
MD
git_commit_all "feat(invoice-due-dates): add implementation plan"
