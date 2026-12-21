---
title: "AI-First Development Workflow"
purpose: "Feature development process and code generation policy"
updated: 2026-12-21
see_also:
  - maintainer/features/index.yaml
---

# AI-First Development Workflow

**Documentation is the source of truth.** This project is developed using AI.

## Code Generation Policy

Any source-code change — new files, modifications, components/functions/modules, anything outside `maintainer/` and `docs/` — requires explicit user instruction ("implement this", "write the code", "create the file", "make these changes"). Reading, analyzing, planning, and editing documentation under `maintainer/` or `docs/` never require permission.

## Feature Pipelines

All are `/myspec:*` skills. Pick the route by size first, say in one line which one you take and why, and let the user overrule it.

- **Small change:** no pipeline. Make the change directly, with a test when behavior changes. All of these must hold; when unsure, use a pipeline:
  - at most one open decision that the user would want to make
  - no change to login or permissions, payments, stored data (schema, migration), or a public API or other external contract, and no new dependency
  - about 5 files and 100 lines at most
- **New feature:** `feature-spec` → `feature-spec-review` → `feature-tech-spec` → `feature-tech-spec-review` → `feature-plan` → `feature-implement` → `feature-complete`
- **Modification:** `feature-update` → `feature-plan` → `feature-implement` → `feature-complete`

A request for requirements, a spec or a design takes a pipeline whatever its size. When a small change outgrows its limits, stop, say what grew, and offer the pipeline: `feature-update` when a spec exists, otherwise `feature-spec`. Carry over what you learned and keep the code on the branch.

Autopilot (the user says "autopilot" or "proceed without asking", or passes `--autopilot`) changes who answers each stage's questions, never the route or which stages run. Unless every small-change condition holds, invoke each stage's skill, starting at `feature-spec` for a new feature, and never write a spec or code yourself: code is written inside `feature-implement` once the pipeline reaches it, and that hand-off counts as the instruction the Code Generation Policy asks for.

## Documentation Requirements

New feature → `maintainer/features/{feature}/` (layout and status rules: `.claude/rules/feature-docs.md`, loaded with those files); feature changes → update the same directory; architecture decisions → `maintainer/decisions/`; a new app, package, or top-level command → the topology file named in `.myspec.json` (`/myspec:backbone-sync` audits it). Every markdown file under `maintainer/` carries YAML frontmatter — enforced by the `validate-frontmatter.sh` PreToolUse hook (`maintainer/ideas/` exempt).

## Diagrams

Draw a diagram when an explanation for a person covers 3 or more components or actors, a state machine, an architecture, or a before/after change to a flow. Skip it when one sentence covers the flow. Pick the format by where the reader sees it:

| Destination | Format |
|---|---|
| A rendered file: spec, tech-spec, PR description, docs | Mermaid. In a before/after pair, mark added, changed and removed steps |
| A terminal reply | ASCII boxes and arrows, 15 lines or fewer, because the terminal prints Mermaid as source text. When Visual Buddy is running, show it there instead |
| A skill body or agent prompt | No diagram (`.claude/rules/skill-optimization.md`) |
