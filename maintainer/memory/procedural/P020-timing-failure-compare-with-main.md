---
id: P020
type: procedural
hook: "local test suite fails on a timing assertion, loaded machine, parallel sessions, flaky or real, CI green"
polarity: positive
feature: ""
created: 2026-12-29
validated: 2026-12-29
validation_count: 1
triggers: ["took 5 s", "gate budget spent", "fails locally passes in CI", "high load average"]
not_for: ["a failure that is not about time", "a suite that also fails when run alone on an idle machine"]
related: ["P010", "S012"]
---

# Compare a timing failure with main before blaming load or the change

## Procedure (Do This)
1. Read each failed assertion. Go on only when all of them are about elapsed time or a time budget.
2. Extract `hooks`, `lib` and `hooks.json` of `origin/main` into a scratch directory with `git archive`.
3. Run only the failed suites, on the branch and on that copy, at the same time.
4. **Verify**: both pass, or both fail alike: the change is not the cause. Only the branch fails: treat it as a real slowdown.

## Why This Works
Both sides run under the same load, so the change is the only difference left.

## What Fails (Reference Only)
- Calling it load because CI is green → a slowdown that CI's faster machine hides stays unnoticed
- Rerunning the branch alone → a pass does not say whether main is just as close to the limit

## Verification
- [ ] The report names the suites and the result on each side
