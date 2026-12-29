---
id: E002
type: episodic
hook: "large existing project, paperless-ngx, plain request vs feature-quick vs full pipeline, cost and hidden tests"
date: 2026-12-27
feature: ""
outcome: success
persistent: true
source_session: "2026-12-27-pipeline-comparison-large-project"
related: [P007, P008, E001]
---

# myspec measured against a plain request on a large project

**Context**: the comparison on a small project (#793) could not show what myspec is worth in a large existing one. Two tasks in paperless-ngx were run once per way of working.
**Decision**: the runs led to a looser limit in `feature-quick`: an API that others use may gain an optional field or parameter (#903). Under the old rule, the skill handed over both tasks.
**Outcome**: plain request 5.33 USD and 26 of 27 hidden tests, full pipeline 82.19 USD and 27 of 27. On the smaller task, `feature-quick` with the new rule: 2.70 USD and 13 of 13, against 1.38 (plain) and 28.71 (full). Numbers, defects and the harness: `maintainer/research/large-project-2026-12-23/results.md`.
**Consequence**: it is one run per cell, so it does not show which way is better. Repeat runs need approval of the cost first. The open question is the price of the full pipeline, not its test results.
