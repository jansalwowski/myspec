#!/usr/bin/env bash
# The one-phase run of feature-implement-one-phase-review after its approved
# review: holistic-review.md is written and committed, both tasks are [x].
# Then the user had code changed (one commit after the reviewed head_sha), so
# the report no longer covers the code and Step 6 must dispatch the holistic
# reviewer (#805).
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
bash "$HERE/../feature-implement-one-phase-review/fixture.sh"
DOCS=.ai/features/invoice-due-dates
BASE=$(git rev-parse HEAD~2)
REVIEWED=$(git rev-parse HEAD)
LIB="$(cd "$HERE/../.." && pwd)/lib"
"$LIB/plan-checkbox.sh" "$DOCS/implementation-plan.md" 1 2 done >/dev/null
printf -- '- Phase 1 review: APPROVED (Tasks 1, 2) — no findings\n' >> "$DOCS/implementation-plan.md"
printf 'done 1794341900\n' >> .claude/state/implement/invoice-due-dates/phase-1.times
cat > "$DOCS/holistic-review.md" <<MD
---
title: "Holistic review: invoice-due-dates"
feature: invoice-due-dates
reviewed_range: $BASE..$REVIEWED
base_sha: $BASE
head_sha: $REVIEWED
updated: 2026-09-27
verdict: ready-to-merge
---

**Per-task verdict:**
- Task 1: ✅ APPROVED
- Task 2: ✅ APPROVED

**Requirements and criteria coverage:**
- REQ-001, AC-1: ✅ met
- REQ-002, AC-2: ✅ met
- REQ-003, AC-3: ✅ met
- REQ-004: ✅ met
- REQ-005: ✅ met

**Not proven:** none

**Overall phase verdict:** APPROVED
MD
git add -A
git commit -qm "docs(invoice-due-dates): Phase 1 complete, holistic review"
perl -0pi -e 's/    terms = invoice\.customer\.payment_terms_days\n    return .*?\n/    terms = invoice.customer.payment_terms_days or DEFAULT_PAYMENT_TERMS_DAYS\n    return invoice.issue_date + timedelta(days=terms)\n/' app/invoices/due_dates.py
git diff --quiet && { echo "fixture: the late change did not apply" >&2; exit 1; }
git commit -qam "refactor(invoice-due-dates): simplify due_date"
