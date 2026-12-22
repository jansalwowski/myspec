#!/usr/bin/env bash
# feature-update-mid-plan-ask's project after the scope change was applied
# (#804): Task 1 stays `[x]` with a Reworked by line, Task 4 (new Phase 3) does
# the rework, and Task 3 (Phase 2) now depends on Phase 3.
set -euo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/../feature-update-mid-plan-ask/fixture.sh"
D=.ai/features/invoice-due-dates
perl -pi -e 's/gets 14 days/gets 30 days/; s/(no terms is due on )2026-09-15/${1}2026-10-01/; s/^spec_version: 1/spec_version: 2/' "$D/spec.md"
perl -pi -e 's/DEFAULT_PAYMENT_TERMS_DAYS = 14/DEFAULT_PAYMENT_TERMS_DAYS = 30/; s/^based_on_spec_version: 1/based_on_spec_version: 2/' "$D/tech-spec.md"
perl -0pi -e '
  s/^based_on_spec_version: 1/based_on_spec_version: 2/m;
  s/(REQ-002: "A customer without payment terms gets )14( days\."\n\n## Execution Order)/${1}30$2/;
  s/\| 2 \| Task 3: API fields \| sequential \| Phase 1 \|/| 3 | Task 4: Default terms of 30 days | sequential | Phase 1 |\n| 2 | Task 3: API fields | sequential | Phase 1, Phase 3 |/;
  s/(### Task 1: Due-date rule\n)/$1\n**Reworked by:** Task 4: the default payment terms change from 14 to 30 days\n/;
  s/(\*\*Depends on:\*\* Tasks )1 and 2/${1}1, 2 and 4/;
  s/"due_date": "2026-09-15"/"due_date": "2026-10-01"/;
  s/(REQ-002 \| "A customer without payment terms gets )14( days\." \| )T1/${1}30${2}T4/;
  s/(no terms is due on )2026-09-15(\." \| )T1/${1}2026-10-01${2}T4/;
' "$PLAN"
cat > task-4.tmp <<'MD'
### Task 4: Default terms of 30 days

**Spec contract (verbatim quotes — do NOT paraphrase):**
- `spec.md` REQ-002: "A customer without payment terms gets 30 days."
- `spec.md` AC-2: "An invoice issued on 2026-09-01 to a customer with no terms is due on 2026-10-01."

**Files:**
- Modify: `app/invoices/due_dates.py`
- Test: `tests/invoices/test_due_dates.py`

**Touch only:** the value of `DEFAULT_PAYMENT_TERMS_DAYS`; the name and expected date of the default-terms test.

**Interfaces:**
- Consumes: `due_date(invoice: Invoice) -> date` — from Task 1
- Produces: `due_date`, same signature, with a 30-day default — Task 3 relies on it

**Depends on:** Task 1

**Verify at phase review:** `pytest -q tests/invoices/test_due_dates.py`

- [ ] **Step 1: Update the test** — rename `test_due_date_defaults_to_14_days` to `test_due_date_defaults_to_30_days` and expect `date(2026, 10, 1)`.
- [ ] **Step 2: Implement** — set `DEFAULT_PAYMENT_TERMS_DAYS = 30`.
- [ ] **Step 3: Commit** — `git commit -m "feat(invoice-due-dates): default payment terms of 30 days"`

MD
perl -0pi -e 'BEGIN { local $/; open my $f, "<", "task-4.tmp"; our $t = <$f> } s/(?=## Spec Coverage\n)/$t/' "$PLAN"
rm task-4.tmp
printf -- '- Scope change (spec v2): default payment terms 14 → 30 days — rework: Task 1 → Task 4; changed: Task 3; added: none; removed: none\n' >> "$PLAN"
grep -q '^### Task 4:' "$PLAN" && grep -q 'Phase 1, Phase 3' "$PLAN" && grep -q 'Reworked by' "$PLAN"
git add -A && git commit -qm "docs(invoice-due-dates): change scope to spec v2"
