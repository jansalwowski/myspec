---
id: E006
type: episodic
hook: "brainstorm-server file-watching tests fail on macOS, #913, fs.watch late or missing, [watch] lines, not reproduced"
date: 2027-01-01
feature: ""
outcome: partial
persistent: true
source_session: "2027-01-01-friction-prompts-eval-graders-and-v3-23-0"
anchors: [{file: "lib/tests/brainstorm-server/watch-log.cjs", pattern: "^  fs.watch = "}]
related: ["P027", "S014", "P010"]
---

# #913 waits for a real failure, and the tests now report the cause

**Context**: 12 brainstorm-server tests failed a few times on macOS in December 2026. Triage passed 3 of 3 runs, and 36 more suite runs (3 suites, 12 times each) also had no failure.

**Decision**: No fix without a cause. PR #1020 adds a report to each failing test and leaves `server.cjs` unchanged.

**Outcome**: #913 stays open. Late events are more likely than lost ones, but this is not proven: "does NOT send reload for non-.html files" was in the failed list, and it can fail only on an old event that arrives late. No single simulated delay gave exactly the same list. The idle-timeout failure is not explained.

**Consequence**: At the next failure, read the `[watch]` lines above the first `FAIL`:

- `LATE`: replace the fixed sleeps in the tests with a deadline poll.
- `NO EVENT`: users can be affected too, so add a fallback in `server.cjs`.
- Server stalled or gone: file watching is not the cause.
