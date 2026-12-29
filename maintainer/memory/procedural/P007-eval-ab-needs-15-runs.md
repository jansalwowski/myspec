---
id: P007
type: procedural
hook: "eval regression or fix claim, run count, noise, keep traces"
polarity: negative
feature: ""
created: 2026-11-26
validated: 2026-12-04
validation_count: 1
triggers: [eval dip, trigger regression, description change, 3-run check, flaky eval]
not_for: [release-check (has its own statistics)]
related: [P006, E002, P008, P011, P013, P017, S009]
---

# Compare 15 runs on base vs candidate before claiming a regression or a fix

## Procedure (Do This)
1. Screen first: `scripts/evals/run.sh --mode screen` (changed cases, base vs HEAD, 2-3 runs a side). `better` or `worse` settles it.
2. For each `inconclusive` case: `scripts/evals/run.sh --mode screen --runs 15 --case '<c>'` (the screen prints it). Details: `evals/README.md`, "Screen before the 15-run A/B".
3. To read failures, use the traces `run.sh` keeps for runs that did not pass (summary "Kept traces", #712); `MYSPEC_EVAL_KEEP_TRACES=all` keeps the passing runs' too.
4. **Verify**: the gap is larger than about 1 in 10.

## Why This Works
Single and 3-run Sonnet results swing by about 1 in 10 on their own.

## What Fails (Reference Only)
- ✗ 3-run check "confirmed" a wrong fix for the trigger-brainstorm dip (#566, closed).
- ✓ 15-run A/B found the cause: #565 cut "Infers its mode rather than interviewing." (#567, 13/15 → 15/15). When cutting descriptions, keep sentences on how the skill behaves.

## Verification
- [ ] Both sides ran 15 times on the same model
