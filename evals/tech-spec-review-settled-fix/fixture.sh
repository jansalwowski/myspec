#!/usr/bin/env bash
# A draft tech-spec. The File Inventory misses tests/invoices/test_serializers.py,
# which step 2 names: settled. Negative payment terms are left open in Edge
# Cases: the user's decision.
set -euo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/../_fixtures/lib.sh"
myspec_init billing-app "Invoicing web app for small businesses" "Python 3.12, Flask, PostgreSQL"
copy_tree project-due-dates
tech="$AI_DIR/features/invoice-due-dates/tech-spec.md"
perl -ni -e '
  next if /^\| tests\/invoices\/test_serializers\.py \|/;
  s/^status: .*/status: draft/;
  print;
  print "- `payment_terms_days` below 0 (old imports have such rows) → not decided yet.\n" if /^- `payment_terms_days == 0`/;
' "$tech"
register_feature invoice-due-dates draft
git_commit_all "chore: invoice-due-dates tech-spec drafted"
