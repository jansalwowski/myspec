---
id: P024
type: procedural
hook: "group key for errors, truncate to N characters, path length, same error split into rows, fixtures with equal lengths"
polarity: positive
feature: ""
created: 2026-12-31
validated: 2026-12-31
validation_count: 1
triggers: ["normalizeError", "slice(0,", "same error in several rows", "stripVariable", "dedupe key"]
not_for: ["cutting text only for display", "keys built from fixed fields such as an id"]
anchors: [{file: "lib/friction-scan/scan.mjs", pattern: "^function normalizeError"}]
related: ["P012", "S004"]
---

# Clean variable parts before you cut a group key, and test with values of different length

## Procedure (Do This)
1. Take the full text. Replace the variable parts first (paths, numbers, ids), then cut it to a length.
2. Give the test fixtures values of clearly different length, for example paths of 40, 90 and 140 characters.
3. Run old and new code on real transcripts and read every result that changed.
4. **Verify**: the same error with different paths gives one row; different errors give different rows.

## Why This Works
A cut before the cleaning lands at a different place for each path length, so one error gets several keys. No key then reaches the repeat threshold and the row disappears without an error.

## What Fails (Reference Only)
- Fixtures `/w/c1.ts`, `/w/c2.ts`, `/w/c3.ts` → equal and short, so 154 of 154 checks passed with the bug in place (#948). An independent review found it with real paths.

## Verification
- [ ] At least one test repeats an error with paths of different length
