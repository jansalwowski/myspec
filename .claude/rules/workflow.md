---
title: "AI-First Development Workflow"
purpose: "Feature development process and code generation policy"
updated: 2026-12-31
see_also:
  - maintainer/features/index.yaml
---

# AI-First Development Workflow

**Documentation is the source of truth.**

## Code Generation Policy

Any source-code change — new files, modifications, anything outside `maintainer/` and `docs/` — requires explicit user instruction ("implement this"). Reading, planning and editing documentation there never needs it.

## Feature Pipelines

All are `/myspec:*` skills. Pick the first route that fits and say which and why in one line, so the user can overrule it. Do not wait for an answer: when the route is a pipeline, invoke its first skill in the same turn, and leave open questions to that skill.

- **Bug fix:** no pipeline when it only restores the intended behavior, in any area. Fix it with a regression test; `root-cause-debugging` when the cause is unclear. A change to intended behavior, a schema or an external contract is not a bug fix.
- **Small change:** no pipeline. Make it directly, with a test when behavior changes, and update every spec line it alters, per `.claude/rules/feature-docs.md`. Try the smallest and largest input and every state an item can be in. End by naming each visible choice the user did not make. All of these must hold; when unsure, take a longer route:
  - at most one open decision the user would want to make
  - no change to login, permissions, payments, stored data (schema, migration), a public API or external contract, and no new dependency
  - about 5 files and 100 lines at most
- **Medium change:** `feature-quick`. One capability that one session can finish, no change to login, permissions or payments; an API others use only gains an optional field or parameter; a schema change only adds.
- **New feature:** `feature-spec` → `feature-spec-review` → `feature-tech-spec` → `feature-tech-spec-review` → `feature-plan` → `feature-implement` → `feature-complete`
- **Modification:** `feature-update` → `feature-spec-review` → `feature-tech-spec-review` → `feature-plan` → `feature-implement` → `feature-complete`

A request only for requirements, a spec or a design takes a pipeline at any size. When a change outgrows its route, stop, say what grew and offer the next one (pipeline: `feature-update` when spec.md and tech-spec.md exist, else the first stage with a missing or unfinished document). Once accepted, a small change asks where the work goes (`maintainer/work-isolation.md`). Tell the next stage what you learned and which code exists, to review, not rewrite.

Autopilot (the user says "autopilot" or "proceed without asking", or passes `--autopilot`) changes who answers each stage's questions, never the route or which stages run. Unless a shorter route fits, invoke each stage's skill, starting at `feature-spec` for a new feature, and never write a spec or code yourself: `feature-implement` writes the code, and reaching it counts as the instruction the Code Generation Policy asks for.

## Documentation Requirements

New feature → `maintainer/features/{feature}/` (layout and status rules: `.claude/rules/feature-docs.md`, loaded with those files); feature changes → update the same directory; architecture decisions → `maintainer/decisions/`; a new app, package, or top-level command → the topology file named in `.myspec.json` (`/myspec:backbone-sync` audits it). Every markdown file under `maintainer/` carries YAML frontmatter (`maintainer/ideas/` and `maintainer/playbooks/` exempt); a hook enforces it.

## Diagrams

Draw a diagram when an explanation for a person covers 3 or more components or actors, a state machine, an architecture, or a before/after change to a flow, unless one sentence does. In a rendered file (spec, tech-spec, PR description, docs) use Mermaid; in a before/after pair, mark added, changed and removed steps. In a terminal reply use ASCII boxes and arrows, 15 lines or fewer, no Mermaid; when Visual Buddy is running, show it there instead. A skill body or agent prompt gets no diagram (`.claude/rules/skill-optimization.md`).
