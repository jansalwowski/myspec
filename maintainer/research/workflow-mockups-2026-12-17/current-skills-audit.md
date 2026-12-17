---
title: "Workflow mockups research: gaps in feature-mockup and feature-mockup-review"
created: 2026-12-17
---

# Current mockup skills audit (Explore agent, 2026-12-17)

Key gaps for multi-step workflows:
- No flow/step model: inventory is a flat list of surfaces (feature-mockup/SKILL.md:82-89); no order, entry/exit, branches, back path.
- No shared state across steps: "Inline mock data only" (:47), "Static only" (:101): review/summary steps drift from earlier inputs.
- Flow diagram only in --explore breadboard, throwaway (references/explore.md:11,27,37).
- Links checked for existence only (`href="#mock-path"` :49; review C·Targets Resolve :71): no Back/Next pairs, cancel exits, deep entry, error dead ends.
- States per surface only (:86; review :59); no save/resume, partial-commit failure, progress indicator rule.
- Build + verify per file, sequential (:95, :104-107); no whole-flow pass.
- "Consistency" = visual idioms only (review :66, blueprints/mockup.md:111-112); not labels, field names, CTA copy, carried data.
- Traceability surface→AC only; scenarios.md journeys (feature-spec/references/scenarios.md:22-28) used for sample data, not walked.
- Flow rules exist only as scattered catalog bullets: review references core.md:8-9, forms.md:13,16, states.md:16-25, dark-patterns.md:12.

Prior art: issue #662 (closed, "mockups only cover happy path") → edge-cases.md + stress pass. evals-research external.md:69 "transition failure matrix".

Integration points: framework-files/rules/feature-docs.md:11; website/lifecycle.md:61-62; examples/flows/design-first-feature.md; README.md:93-95; scripts/lint-skills.mjs:52-60 SIBLINGS; examples/skills/{name}.md required; blueprints/mockup.md (headings are an API, conventions.md:100); lib/myspec-config.schema.json:107,120; evals/README.md:136-148; feature-mockup-review/references/README.md (possible flows.md catalog).
