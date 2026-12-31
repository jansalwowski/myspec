---
id: E004
type: episodic
hook: "release eval gate, absolute rule, no comparison with the previous tag, blocked release, thresholds, calibrate, #997"
date: 2026-12-31
feature: ""
outcome: success
persistent: true
source_session: "2026-12-31-optimize-evals-tests-and-release"
anchors: [{file: "scripts/evals/compare.mjs", pattern: "failedEveryRun: [0-9]+, failedFirstRun: [0-9]+"}]
related: ["P006", "P007", "S009"]
---

# The release gate judges a release on its own results

**Context**: The old gate compared each release with the previous tag. Most of its code decided when a stored result was still valid, and many past fixes were about that. A new Claude Code minor version, model or test made it run the old version again.

**Decision**: The maintainer approved a rule on the new results alone (#997): 2 or more `regression` cases that fail every run, or 6 or more that fail the first run, block a release. The old version runs only after a block, to explain it, and never changes the verdict.

**Outcome**: A replay of the 31 recorded releases blocks none. In 10,000 simulated trials it blocks 0.1% with nothing broken, 1.1% with 1 broken case and 100% with 2. The eval scripts lost about 600 lines. The run on the old version was tested only with a stub and a dry run.

**Consequence**: A small score drop in cases that still pass blocks nothing, so read the mean change in the report. Before changing a threshold or growing the suite a lot, replay the baselines and run `scripts/evals/calibrate.mjs`. Do not bring the comparison back to catch small drops: use the 15-run A/B (P007).
