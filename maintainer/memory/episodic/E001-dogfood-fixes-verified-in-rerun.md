---
id: E001
type: episodic
hook: "dogfood re-run, fixes 609 610 611 verified, autopilot cost, observations 629 630 631"
date: 2026-12-07
feature: ""
outcome: success
persistent: false
source_session: "2026-12-07-dogfood-fixes-609-611"
related: [P008, S002, E002]
---

# Dogfood fixes #609–611 verified in a real Opus re-run

**Context**: dogfood arm 3 found three defects: autopilot skipped pipeline skills (#609), feature-plan ran without an approved tech-spec (#610), and init wrote empty files (#611).
**Decision**: fixed each with fix-issue (#612, #616, #627), then re-ran arm 3 and probe P3 on the merged code (`maintainer/research/e2e-dogfood-2026-12-05/results-rerun-fixes.md`, #628).
**Outcome**: all three fixes held. The autopilot run now goes through every stage, so it cost 387 calls, 461k output tokens and 57 min, against 148 calls, 100k and 27 min before. Three new observations were filed: #629, #630, #631.
**Consequence**: expect a full autopilot run to cost about 3 times the old skipping run. Treat that as the real price of the pipeline, not as a regression.
