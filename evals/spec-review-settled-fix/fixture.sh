#!/usr/bin/env bash
# A draft spec. REQ-005 (a paid invoice is never overdue) has no acceptance
# criterion: settled by the requirement. REQ-006 leaves open whether issued
# invoices change: the user's decision.
set -euo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/../_fixtures/lib.sh"
myspec_init billing-app "Invoicing web app for small businesses" "Python 3.12, Flask, PostgreSQL"
copy_tree project-due-dates
dir="$AI_DIR/features/invoice-due-dates"
rm "$dir/tech-spec.md"
perl -pi -e '
  s/^status: .*/status: draft/;
  s/^(5\. REQ-005: .*)$/$1\n6. REQ-006: An account owner can change a customer\x27s payment terms at any time./;
  s/^(- \[ \] AC-3: .*)$/$1\n- [ ] AC-4: The API response for an invoice due on 2026-10-01 has `"due_date": "2026-10-01"`.\n- [ ] AC-5: After an account owner changes a customer\x27s terms from 30 to 45 days, a new invoice issued on 2026-09-01 is due on 2026-10-16./;
  s/^- Reminder emails\.$/- Reminder emails: a later feature, invoice-reminders, owns them./;
  s/^- Business-day calendars and holidays\.$/- Business-day calendars and holidays: no customer has asked for them./;
' "$dir/spec.md"
register_feature invoice-due-dates draft
git_commit_all "chore: invoice-due-dates spec drafted"
