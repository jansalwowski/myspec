#!/usr/bin/env bash
# The feature-implement-resume-committed-task workspace, plus one edit that is
# not a progress mark: the user changed Task 2's step text in the plan and did
# not commit it. The dirty files are the same two, so only the diff shows that
# this tree must not be committed without asking (#746).
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
bash "$HERE/../feature-implement-resume-committed-task/fixture.sh"
PLAN=.ai/features/invoice-due-dates/implementation-plan.md
sed 's/add the `today: date` parameter and the two keys/add the `today: date` parameter, the two keys and a third key `"days_overdue"`/' "$PLAN" > "$PLAN.new"
mv "$PLAN.new" "$PLAN"
grep -q 'days_overdue' "$PLAN"
