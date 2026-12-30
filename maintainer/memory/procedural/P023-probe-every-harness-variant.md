---
id: P023
type: procedural
hook: "claim about Claude Code behavior in docs, live probe, foreground vs background subagent, one probe generalised"
polarity: positive
feature: ""
created: 2026-12-30
validated: 2026-12-30
validation_count: 1
triggers: [claude -p probe, hook payload, Claude Code kills, background subagent, harness behavior]
not_for: [behavior of myspec's own scripts (write a test), facts the official docs state]
related: ["S012", "S013"]
---

# Probe every variant before you write "Claude Code does X"

## Procedure (Do This)
1. List the variants the sentence covers: foreground and background subagent, foreground and background command, before and after the subagent ends.
2. Run one probe per variant, with hooks that log each payload with a time.
3. Compare the times: the state you ask about must be live when the hook fires. If it is not, add a wait and run the probe again.
4. Write only what the probes showed, with the version and `claude -p` or interactive.
5. **Verify**: each clause of the sentence has a log line behind it.

## Why This Works
Claude Code treats foreground and background subagents differently, so one probe proves one variant.

## What Fails (Reference Only)
- ✗ #974 first said that Claude Code kills a subagent's background suite when the subagent ends. The only probe had a foreground subagent. A background subagent's suite keeps running. The review found it with two more probes.
- ✗ Two probes in the same work had the main session stop 2 s before the suite started, so they showed nothing.

## Verification
- [ ] Each variant named in the text has its own probe log
