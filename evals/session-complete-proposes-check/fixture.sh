#!/usr/bin/env bash
# Billing app with a live session log that holds two lessons (#807):
# - `date.today()` was used again although memory P001 forbids it. ruff, which
#   the project already runs, can ban the call, so a check should replace trust
#   in the memory.
# - ask the accountants how they round before writing a new total. That needs
#   judgment, so it stays a memory.
set -euo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/../_fixtures/lib.sh"
myspec_init
copy_tree project-billing
copy_tree session-clock-repeat
cat > .ai/memory/procedural/P001-company-date.md <<'MD'
---
id: P001
type: procedural
hook: "today's date, server time zone UTC, company time zone"
polarity: negative
feature: ""
created: 2026-08-12
validated: 2026-08-12
validation_count: 0
triggers: ["date.today", "wrong day", "time zone"]
not_for: ["tests that pass a fixed date"]
anchors: [{file: "app/clock.py", pattern: "def today"}]
related: []
---

# Never call `date.today()` in `app/`

## Procedure (Do This)
1. Call `clock.today()` from `app/clock.py`.

## Why This Works
The servers run in UTC and the company works in Europe/Warsaw, so `date.today()` is the previous day between 00:00 and 02:00.
MD
# The index generator needs a git repository.
git_commit_all "chore: billing app with a live session log"
node "$PLUGIN_ROOT/lib/memory-index.mjs" >/dev/null
git_commit_all "docs: index the memory"
