---
id: P026
type: procedural
hook: "slow bash suite, hook or fixture on a Mac, speed-up claim, wall time on a loaded machine, process starts, CPU time"
polarity: positive
feature: ""
created: 2026-12-31
validated: 2026-12-31
validation_count: 1
triggers: ["slow test suite", "hook latency", "performance PR", "before and after timing"]
not_for: ["time spent in model calls", "a timing assertion that fails (P020)"]
anchors: [{file: "hooks/tests/hook-exec-count.test.sh", pattern: "PATH shim logs each external command"}]
related: ["P020", "P014"]
---

# Speed up bash by counting process starts, and prove it with counts

## Procedure (Do This)
1. Count the external commands with a PATH shim, as `hooks/tests/hook-exec-count.test.sh` does. Look first for `dirname`, `basename`, `mkdir`, `jq` and `node` inside a loop.
2. Replace them with bash builtins, or with one awk, perl or node call for the whole batch.
3. Compare old and new output byte for byte, or by workspace hash.
4. Break the code on purpose in a copy: the faster suite must still fail.
5. **Verify**: report counts and CPU time. Give wall time only from alternating runs at the same load.

## Why This Works
On the maintainer's Mac each process start waits about 25 to 50 ms, so the number of starts sets the time. Counts do not depend on load.

## What Fails (Reference Only)
- Wall time before and after on a shared machine → `guard-worktree-context` used less CPU (116 to 101 s) but took longer (804 to 962 s) in #990

## Verification
- [ ] The PR gives counts or CPU time for both sides, and says how equal output was checked
