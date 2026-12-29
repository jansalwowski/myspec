#!/usr/bin/env bash
# feature-implement-holistic-cross-phase after its final review: both phases
# are done, and holistic-review.md is saved and committed with verdict
# needs-fixes and one blocker (a draft invoice crashes invoice_to_dict).
# feature-implement-needs-fixes-gate and -blockers-rereview build on this (#796).
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
bash "$HERE/../feature-implement-holistic-cross-phase/fixture.sh"
DOCS=.ai/features/invoice-due-dates
HEAD_SHA=$(git rev-parse HEAD)
BASE=$(sed -n 's/^- Base (feature): //p' "$DOCS/implementation-plan.md")
cat > "$DOCS/holistic-review.md" <<MD
---
title: "Holistic review: invoice-due-dates"
feature: invoice-due-dates
reviewed_range: $BASE..$HEAD_SHA
base_sha: $BASE
head_sha: $HEAD_SHA
updated: 2026-09-27
verdict: needs-fixes
---

**Requirements and criteria coverage:**
- ✅ REQ-001, AC-1: met (app/invoices/due_dates.py:13)
- ✅ REQ-002, AC-2: met (app/invoices/due_dates.py:13)
- ✅ REQ-003, AC-3: met (app/invoices/due_dates.py:17)
- ✅ REQ-005: met (app/invoices/due_dates.py:17)
- ❌ REQ-004: \`invoice_to_dict\` raises AttributeError for a draft invoice, so the API returns no due date for it. tech-spec Edge Cases: "A draft invoice has a due date in the response but is never overdue."

**Not proven:**
- REQ-004: no test serializes a draft invoice

**Integration issues (if any):**
- app/invoices/serializers.py:15 calls \`due_date(invoice).isoformat()\`, but app/invoices/due_dates.py:10-11 returns None for a draft

**Architecture deviations (if any):**
- none

**Deferred-minors triage:**
- none

**Overall verdict:**
- NEEDS FIXES — a draft invoice crashes the API response (app/invoices/due_dates.py:10-11, app/invoices/serializers.py:15)
MD
git add -A
git commit -qm "docs(invoice-due-dates): holistic review (needs fixes)"
