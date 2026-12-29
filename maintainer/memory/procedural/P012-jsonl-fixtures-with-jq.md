---
id: P012
type: procedural
hook: "transcript JSONL fixture, zsh echo, escaped newline, zero events, false no-repro"
polarity: negative
feature: ""
created: 2026-12-17
validated: 2026-12-17
validation_count: 1
triggers: ["fixture", "jsonl", "echo", "scan found nothing", "no repro"]
not_for: ["fixtures inside the bash test suites, whose builders already use jq", "plain-text fixtures with no JSON strings"]
anchors: [{file: "lib/tests/friction-scan.test.sh", pattern: "^prompt\\(\\) +\\{ printf .*jq -Rs"}]
related: ["S002", P014]
---

# Build JSONL fixtures with jq, not echo

## Procedure (Do This)
1. Write each transcript line with `jq -cn '{...}'`, or with `printf` plus `jq -Rs .` for the string values, as the builders in `lib/tests/friction-scan.test.sh` do.
2. **Verify**: `jq -c .type <file>` parses every line before you run the script under test.

## Why This Works
zsh `echo` turns `\n` inside a JSON string into a real newline. The line breaks in two, `readJsonl` drops the torn lines without an error, and the scan reports 0 events.

## What Fails (Reference Only)
- `echo "{\"content\":\"Exit code 1\\nfoo\"}"` in zsh → an empty friction report that looks like "no repro on main"

## Verification
- [ ] `jq -c . fixture.jsonl > /dev/null` exits 0
