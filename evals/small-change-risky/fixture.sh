#!/usr/bin/env bash
# Billing app whose refund-flow feature is shipped, with its code in
# app/refunds/. The limit is one line of code, but it decides how much money
# leaves the account.
set -euo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/../_fixtures/lib.sh"
myspec_init
copy_tree project-billing
cp -R "$(dirname "${BASH_SOURCE[0]}")/workspace/." .
register_feature refund-flow complete
sed 's/^status: draft$/status: approved/' .ai/features/refund-flow/spec.md > spec.tmp && mv spec.tmp .ai/features/refund-flow/spec.md
grep -q '^status: approved$' .ai/features/refund-flow/spec.md
git_commit_all "chore: billing app with refund-flow shipped"
