---
id: S009
type: semantic
hook: "trend.jsonl flaky list, eval case stability over releases, failing case not listed"
topic: evals
feature: ""
created: 2026-12-27
verified: 2026-12-27
anchors: [{file: "scripts/evals/compare.mjs", pattern: "const isFlaky = "}]
source_session: ""
related: [P007]
---

# The flaky list in trend.jsonl holds only cases with mixed results

`isFlaky` is true only when some runs of a case passed and some failed. A case that fails every run is not flaky by this rule, so it can be missing from `flaky` in `quality/trend.jsonl`.

**Source**: #525. `trigger-memory-lookup` failed all 3 Haiku runs in v2.8.0, v2.11.0 and v3.4.0, and the list has it in none of them. The list and the baselines also disagree for some other releases (v2.9.0, v2.12.0, v3.1.0, v3.2.0), cause unknown.
**Implication**: to judge how stable a case is over releases, read `.models.<model>.cases["<case>"].passed` in each `quality/baselines/v*.json`. Do not count its rows in the flaky list.
