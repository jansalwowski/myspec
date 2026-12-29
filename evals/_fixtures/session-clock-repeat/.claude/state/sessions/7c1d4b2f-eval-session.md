---
session_id: "7c1d4b2f-eval-session"
topic: "auto: monthly report"
feature: "monthly-report"
mode: "implementation"
started: 2026-10-01 09:10
status: active
auto_created: true
worktree: ""
---

<!-- Live logs live in .claude/state/sessions/ (gitignored, primary checkout); archives in .ai/memory/sessions/archive/ -->

# Session: auto: monthly report

## Context
Monthly report with the totals of the previous month.

## Log

| # | Action | File(s) | Result | Attempt | Type | Note |
|---|--------|---------|--------|---------|------|------|
| 1 | Wrote report_month with `date.today()` | app/reports/monthly.py:11 | ❌ | 1 | P | wrong month between 00:00 and 02:00: the servers run in UTC, the company works in Europe/Warsaw |
| 2 | Replaced it with `clock.today()` from app/clock.py, added a test | app/reports/monthly.py, tests/reports/test_monthly.py | ✅ | 2 | P | 3 tests pass, ruff clean |
| 3 | Rounded the tax once on the total | app/reports/monthly.py:18 | ❌ | 1 | P | the accountants' book differed by 2 cents; nobody had told us how they round |
| 4 | Asked the accountants, then rounded the tax per line | app/reports/monthly.py:18 | ✅ | 2 | P | ask the accountants how they book an amount before writing a new total |

## Insights
- `date.today()` gives the server's UTC date. Code in `app/` needs `clock.today()`.
- How an amount is rounded is an accounting decision. Ask the accountants before writing a new total.

## Outcome
<!-- Fill on session-complete -->
- **What worked**:
- **Root cause**:
- **Key insights**:

## Extraction Candidates
<!-- Fill on session-complete — proposed typed memories -->
- [ ] [type] description

## Files touched
- app/reports/monthly.py
- tests/reports/test_monthly.py
