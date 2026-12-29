---
id: P010
type: procedural
hook: "CI does not run tests, missing CI coverage claim, filing a CI issue"
polarity: negative
feature: ""
created: 2026-12-07
validated: 2026-12-07
validation_count: 1
triggers: [CI never runs, tests not in CI, missing CI job, test runner glob]
not_for: [a failing CI job (read its log for the error), local test runs]
anchors: [{file: "lib/tests/brainstorm-server.test.sh", pattern: "suites passed"}]
related: [P011, S010]
---

# Read the CI job log before you claim CI does not run a test

## Procedure (Do This)
1. Find the job that should run the test, then read its log: `gh run view <run-id> --log --job <job-id> | grep <test name>`.
2. Also look for runner scripts that the workflow globs pick up, such as `lib/tests/*.test.sh`, which can call a whole folder of suites.
3. **Verify**: the log has no line for the test before you file the issue.

## Why This Works
A workflow file can run a test without naming it: a glob matches a runner script, and that script runs the suites.

## What Fails (Reference Only)
- ✗ #625 said the `lib/tests/brainstorm-server/` suites never ran in CI. It was filed after a grep of `.github/` only. `lib/tests/brainstorm-server.test.sh` (since 400d578) runs all 10 suites, and run 47840941291 logs "brainstorm-server: 10/10 suites passed". Closed as not planned.

## Verification
- [ ] The issue quotes the CI log, not only the workflow file
