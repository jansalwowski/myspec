---
id: P013
type: procedural
hook: "issue asks for subagents, Agent dispatch in a skill, fold pair, inline vs subagent cost"
polarity: positive
feature: ""
created: 2026-12-17
validated: 2026-12-17
validation_count: 1
triggers: [subagent, Agent dispatch, fan out, separate contexts, fix-issue, fold pair]
not_for: [run-count questions for one case (P007), release-check statistics]
anchors: [{file: "evals/README.md", pattern: "^## Fold pairs"}]
related: [P007, S005]
---

# Run the fold pair before a PR that adds a subagent to a skill

## Procedure (Do This)
1. Build both arms per `evals/README.md` "Fold pairs": the subagent arm with Agent granted, and the inline arm with `disallowed_tools: [Agent]` plus a `no-dispatch` grader. Both arms use the same prompt and caps, and the same outcome graders.
2. Run `scripts/evals/run.sh --mode full --runs 3 --models sonnet --case '<pair-glob>'`, then `node scripts/evals/fold-compare.mjs .eval-results/<run>/`.
3. Keep the subagent only on `keep-subagent`. On `fold-candidate`, ask the maintainer before writing the PR.
4. **Verify**: the outcome graders can tell the arms apart. If both arms pass at 100 %, the grader has reached its limit and proves nothing.

## Why This Works
An issue that asks for subagents states a belief about quality, not a measurement. The pair measures it at the cost the user pays.

## What Fails (Reference Only)
- ✗ #676 asked for 3 subagents in brainstorm's wide pass. The fold pair (Sonnet, 3 runs an arm) gave `fold-candidate`: 2 of 3 at $0.66 a run against 3 of 3 at $0.12 inline. Without the pair, the PR would have shipped the more expensive version. #680 shipped the one-context version, and #681 asks for a grader that can measure anchoring.

## Verification
- [ ] `fold-compare.mjs --lint` exits 0
- [ ] The verdict and both arms' run cost are in the PR body
