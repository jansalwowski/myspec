---
id: P011
type: procedural
hook: "near-miss eval case, skill must not trigger, grader passes on empty run"
polarity: positive
feature: ""
created: 2026-12-07
validated: 2026-12-07
validation_count: 1
triggers: [near-miss case, tool_used max 0, negative grader, new eval case, check-graders]
not_for: [trigger cases that require a skill, llm graders]
anchors: [{file: "evals/nearmiss-skill-verify-pr/graders/read-the-diff.md", pattern: "input_match"}]
related: [P007, P010, P017]
---

# Give every near-miss eval case a positive grader

## Procedure (Do This)
1. Keep the "skill X not used" grader (`tool_used`, Skill, `max: 0`).
2. Add a grader for what the run must do instead, for example `tool_used` Bash with `input_match: 'git\s+(?:diff|log|show)\b'`, `min: 1`.
3. Add `grader-samples.json` with a pass and a fail sample for it (`scripts/evals/check-graders.mjs` requires them).
4. **Verify**: `node scripts/evals/check-graders.mjs` passes.

## Why This Works
A grader that only forbids a skill also passes a run that does nothing, so the case cannot fail for the wrong reason.

## What Fails (Reference Only)
- ✗ `nearmiss-skill-verify-pr` first shipped with only `not-skill-verify`. The review of #635 found it. The fix added `read-the-diff`.

## Verification
- [ ] The case has at least one grader with `min` of 1 or more
