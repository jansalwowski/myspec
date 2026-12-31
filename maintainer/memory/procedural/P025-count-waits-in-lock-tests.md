---
id: P025
type: procedural
hook: "flaky lock or wait test, stubbed sleep, wall-clock limit in a test, endless wait, full disk"
polarity: positive
feature: ""
created: 2026-12-31
validated: 2026-12-31
validation_count: 1
triggers: ["sleep() { :; }", "test fails once under load", "waits past the limit", "claim_file", "takeover"]
not_for: ["a suite that is slow on both main and the branch (P020)", "tests with no wait loop"]
anchors: [{file: "lib/tests/stop-gate-run.test.sh", pattern: "sleep\\(\\) \\{ waits="}]
related: ["P020", "P014"]
---

# Count the waits in a lock test; do not remove them

## Procedure (Do This)
1. When a wait test fails once, ask which code its stubs skip before you raise the time limit.
2. Replace `sleep` with a function that counts its calls and ends the test at a maximum.
3. When a branch depends on age, make the lock old enough, so that the takeover path runs.
4. Assert the exact number of waits, and add a case where the wait must go on (a live holder).
5. **Verify**: run the real function once with nothing stubbed, in the failing condition (a full `--tmpfs` in a container).

## Why This Works
A lock's age comes from real time. With `sleep` as a no-op the lock never gets old, so the code for old locks never runs, and the test passes without it.

## What Fails (Reference Only)
- `sleep() { :; }` with a 5 s real-time limit → failed once under load and looked flaky. It hid a real bug: on a full disk two locks waited without end (#970).
- Asserting only "it ended" → a changed limit still passes.

## Verification
- [ ] The test fails when the limit in the wait loop is removed
