---
title: "Maintainer research index"
updated: 2027-01-01
---

# Research index

Research, audits and plans behind myspec's design. Read the matching row before you change that area.

| Doc | Date | Status | Read before changing |
|-----|------|--------|----------------------|
| [framework-audit-2026-07-31.md](./framework-audit-2026-07-31.md) | 2026-07-31 | done (v1.18.0) | skill token budgets, cross-skill consistency |
| [myspec-2.0-breaking-changes.md](./myspec-2.0-breaking-changes.md) | 2026-09-02 | shipped 2.0 | a major release plan; always-loaded rules |
| [quality-monitoring-research-2026-09-29.md](./quality-monitoring-research-2026-09-29.md) | 2026-09-29 | built | quality gate layers (`maintainer/conventions.md`, "Quality gates") |
| [hooks-refactor-plan-2026-10-03.md](./hooks-refactor-plan-2026-10-03.md) | 2026-10-03 | shipped 2.11 / 3.0 | hooks, stop gate, session state |
| [myspec-3.0-breaking-changes.md](./myspec-3.0-breaking-changes.md) | 2026-10-04 | shipped 3.0 | a major release plan |
| [evals-research-2026-10-07/](./evals-research-2026-10-07/README.md) | 2026-10-07 | built | evals, graders, eval cost |
| [e2e-dogfood-2026-12-05/](./e2e-dogfood-2026-12-05/README.md) | 2026-12-05 | all arms and probes done; arm 3 and P3 re-run after fixes | end-to-end pipeline testing, simulated-user runs |
| [workflow-mockups-2026-12-17/](./workflow-mockups-2026-12-17/README.md) | 2026-12-17 | shipped v3.15.0 as `feature-mockup --flow` | multi-step workflow mockups |
| [pipeline-vs-plain-2026-12-21/](./pipeline-vs-plain-2026-12-21/README.md) | 2026-12-22 | done (v3.16.1) | which pipeline stages run by default, small-change path, pipeline cost; `quick.md`: the middle path `feature-quick` (#792) |
| [playbooks-2026-12-20/](./playbooks-2026-12-20/README.md) | 2026-12-20 | ships in v3.21.0 | playbooks, user-defined stage order, autopilot runs |
| [large-project-2026-12-23/](./large-project-2026-12-23/results.md) | 2026-12-23 | done (v3.17.0), one run per arm; `feature-quick` again with the rule of #903 on 2026-12-27 | pipeline value and cost in a large existing project, when `feature-quick` hands over (#792) |
| [spec-review-builder-questions-2026-12-23.md](./spec-review-builder-questions-2026-12-23.md) | 2026-12-23 | done: the reviewer lists a builder's questions first (#794) | `feature-spec-review/reviewer.md`, any review checklist |
| [tech-spec-review-lenses-2026-12-24.md](./tech-spec-review-lenses-2026-12-24.md) | 2026-12-24 | done: no lens option, one new line on reading the code (#677) | `feature-tech-spec-review/reviewer.md`, several reviewers in one review |
| [plan-reviewer-2026-12-23.md](./plan-reviewer-2026-12-23.md) | 2026-12-23 | done: no reviewer stage, one new self-check item (#808) | the feature-plan self-check, a fresh reviewer for plans |
| [check-stage-2026-12-24.md](./check-stage-2026-12-24.md) | 2026-12-24 | done for the check stage: off by default; `verify`, lenses and `implement-review` need more real runs (#591) | feature-implement's evaluator stages, the phase reviewer prompt, `workflows/implement-phase.js` |
| [spec-probe-verification-gate.md](./spec-probe-verification-gate.md) | 2026-09-07 | shipped 3.0 | feature-implement probe gate |
| [evals-case-history-2026-12-29.md](./evals-case-history-2026-12-29.md) | 2026-12-29 | history | an eval case's tier, or why a case is held back |
| [friction-prompts-2026-12-31.md](./friction-prompts-2026-12-31.md) | 2026-12-31 | done (#1008) | how friction-scan groups rows and prompts, session-complete step 7 |
| [worktree-guard-blocks-2027-01-01.md](./worktree-guard-blocks-2027-01-01.md) | 2027-01-01 | done: 75 of 279 blocks were right (#981) | `guard-worktree-context.sh`, which commands it blocks |
| [long-project-2027-01-01/](./long-project-2027-01-01/results.md) | 2027-01-01 | stage 1 done, without myspec: plain Claude lost no earlier decision, so stage 2 needs harder tasks | whether the feature docs pay off over several changes, a light alternative to the pipeline |

User-facing docs stay in `docs/` (upgrade guides, stop gate, field metrics, friction report, project settings).

New research: add a file here named `<topic>-<YYYY-MM-DD>.md` with `title` and `created` frontmatter, and a row above.
