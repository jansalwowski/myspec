---
id: P027
type: procedural
hook: "diagnostic output for a flaky test, failure report, event late or missing, stalled or dead process, simulate each cause"
polarity: positive
feature: ""
created: 2027-01-01
validated: 2027-01-01
validation_count: 1
triggers: ["add logging to a flaky test", "NO EVENT", "no reliable repro", "intermittent", "report on failure"]
not_for: ["a failure you can reproduce (debug it directly)", "a timing failure under load (P020)"]
anchors: [{file: "lib/tests/brainstorm-server/watch-report.cjs", pattern: "THE SERVER PROCESS IS GONE"}]
related: ["P020", "P025", "S014", "E006"]
---

# A failure report must rule out a dead or stalled process first

## Procedure (Do This)
1. List every cause that gives the same symptom, including "the process is gone" and "the process is stalled".
2. Let the report ask the process for a sign of life. Do not conclude from silence.
3. Collect the report before the test's cleanup kills the process, and wait long enough for a late result.
4. Simulate each cause in the real suite and read the report: late, missing, stalled, killed.
5. Check that each positive signal can fail: run the probe without the thing it should detect.
6. **Verify**: an independent reviewer looks only for reports that lead to a wrong conclusion.

## Why This Works
The report is read once, months later, by someone who cannot repeat the failure. A wrong line sends the fix to the wrong place.

## What Fails (Reference Only)
- Simulating only late and missing events → a killed server was reported as "NO EVENT, a new watcher works", which blames `fs.watch` (#1020, first version).
- Logging a stall only when it ends → a stall that is still going on is invisible.
- A file written twice → the late event of the first write is counted for the second.

## Verification
- [ ] Each simulated cause gives a different report
- [ ] A passing test prints nothing and does not wait
