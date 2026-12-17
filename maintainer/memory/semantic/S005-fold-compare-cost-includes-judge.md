---
id: S005
type: semantic
hook: "fold-compare cost per run, judge cost included, subagent cost ratio inflated"
topic: evals
feature: ""
created: 2026-12-17
verified: 2026-12-17
anchors: [{file: "scripts/evals/fold-compare.mjs", pattern: "cost: \\(r\\.costUsd \\?\\? 0\\) \\+ \\(r\\.judgeCostUsd"}]
source_session: "2026-12-17-fix-676-brainstorm-wide-pass"
related: [P013]
---

# fold-compare's cost per run includes the LLM judge's cost

`scripts/evals/fold-compare.mjs` reports cost per run as `costUsd + judgeCostUsd`. A subagent arm leaves a longer transcript, so its LLM-judge cost is higher, and the ratio between the arms looks larger than the run cost alone.

**Source**: the #676 fold pair. Its subagent arm cost 7.3 times the inline arm with grading included, and 5.4 times on run cost alone ($0.66 against $0.12). The independent review of #680 caught the overstated number.
**Implication**: when you quote what a subagent costs users, use the mean `costUsd` from `aggregate-result.json`, and give the cost with grading only as a second figure.
