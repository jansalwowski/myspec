#!/usr/bin/env bash
# A draft tech-spec whose Decisions reject three alternatives: a list filter
# (users notice it, spec.md is silent), methods on the model (nobody
# notices), and business days (spec.md puts them out of scope) (#848).
set -euo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/../_fixtures/lib.sh"
myspec_init billing-app "Invoicing web app for small businesses" "Python 3.12, Flask, PostgreSQL"
copy_tree project-due-dates
tech="$AI_DIR/features/invoice-due-dates/tech-spec.md"
perl -pi -e 's/^status: .*/status: draft/' "$tech"
cat >> "$tech" <<'MD'

## Reuse audit

| Candidate | Surface | Decision | Reason |
|-----------|---------|----------|--------|
| invoice_to_dict | app/invoices/serializers.py | reuse | gains the two fields |

## Decisions

### Where the rules live
- **Decision**: pure functions in `app/invoices/due_dates.py`.
- **Context**: the serializer and the tests need the same rules.
- **Alternatives**: methods on the `Invoice` model. Rejected because the models hold data only.
- **Consequences**: callers import one more module.

### How late invoices are shown
- **Decision**: an `overdue` flag on each invoice in the API response.
- **Context**: account owners look for late invoices.
- **Alternatives**: an `overdue=true` filter on the invoice list, so that an account owner sees only the late ones. Rejected because it needs a second query and a new index.
- **Consequences**: a client that wants only late invoices sorts them out itself.

### Which days count
- **Decision**: calendar days.
- **Context**: REQ-001.
- **Alternatives**: business days. Rejected because spec.md puts them out of scope.
- **Consequences**: a due date can fall on a weekend.
MD
register_feature invoice-due-dates draft
git_commit_all "chore: invoice-due-dates tech-spec drafted"
