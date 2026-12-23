# `/myspec:feature-spec` — examples

Creates `spec.md` + `dependencies.md` for a new feature, and adds a manifest entry. When `spec.md` is still a brief (`stage: brief`, from `/myspec:feature-requirements`), it completes that file in place instead. The skill asks clarifying questions, drafts the documents, and waits for approval before writing. After approval it offers the optional `scenarios.md` + `seed.json` step, plus `flow.yml` for a bigger workflow (`/myspec:feature-spec {feature} scenarios`, `seed-data` or `flow` runs one of them alone on an existing spec).

**Contents**

- [Greenfield — small self-contained feature](#greenfield--small-self-contained-feature)
- [Feature with cross-feature dependencies](#feature-with-cross-feature-dependencies)
- [Skill recommends decomposing first](#skill-recommends-decomposing-first)
- [Auto-review on — the user sees a reviewed draft](#auto-review-on--the-user-sees-a-reviewed-draft)
- [Completing a brief after mockups](#completing-a-brief-after-mockups)
- [Flow model for a multi-step workflow](#flow-model-for-a-multi-step-workflow)

---

## Greenfield — small self-contained feature

A new, small feature with no dependencies. The skill walks the standard question set and produces a clean spec.

### Setup

The user wants to add a "favorite reports" capability — users star a report and it pins to the top of their list.

### Invocation

```
/myspec:feature-spec favorite-reports
```

### Skill flow

The skill reads `ai/features/index.yaml`, confirms the slug is unused, then asks:

> 1. **Scope** — does favoriting persist across devices, or stay per-device?
> 2. **Limits** — is there a max number of favorites per user?
> 3. **UI placement** — star icon in the report list row, the report header, or both?
> 4. **Out of scope** — sharing a favorite list with other users? Tagging?
> 5. **Auto-review** — run the review automatically once each draft is written (this spec, and its tech-spec later)?

**User**: per-account; no limit; star in list row only; sharing/tagging out of scope; no auto-review, show me the draft first.

The skill drafts `spec.md`:

```yaml
---
title: "Favorite Reports"
status: draft
phase: 1
priority: P2
spec_version: 1
created: 2026-04-30
last_updated: 2026-04-30
---
```

Required sections all present, per `_shared/spec-template.md` — Overview, Goals, Requirements (REQ-001–REQ-004), User Stories (star, unstar, favorites pin to top), Acceptance Criteria (`- [ ] AC-1:` to `AC-5`), Out of Scope (sharing, tagging, max count), Open Questions (none).

`dependencies.md` is short — no feature deps, just a one-liner external dep on the existing `react-icons` star glyph.

Manifest row added:

```yaml
- name: favorite-reports
  title: "Favorite Reports"
  status: draft
  phase: 1
  priority: P2
  depends-on: []
```

### User confirms

```
yes, looks good
```

### Optional step: scenarios and seed data

With the spec approved, the skill offers the two optional files:

> Want test scenarios (`scenarios.md`, Gherkin: happy path, edge cases, error states) and seed data (`seed.json`, matching the data model and those scenarios) now? Either can wait — `/myspec:feature-spec favorite-reports scenarios` or `seed-data` adds it later.

**User**: scenarios yes, seed data later.

The skill writes `scenarios.md` from the three user stories: star (happy path), unstar, favorites pin to top, an edge case for the user with no favorites, and an error state for starring a report the user can no longer see. Each has a Given/When/Then plus an E2E block. No `seed.json`.

### Result

Three files written, manifest updated. The commit prompt stages `scenarios.md` alongside the spec. The skill ends with a hand-off line:

> **Next:** `/myspec:feature-spec-review favorite-reports` — validate the spec before tech-spec.

**Variant: a develop-mode session.** Had the session answered `develop` at the isolation prompt, there would be no commit prompt. The skill prints one line: the spec files stay uncommitted in the main checkout, and `/myspec:feature-implement` Step 0 moves them to `feat/favorite-reports`.

**Variant: the branch is already decided.** On `feat/favorite-reports`, there would be no commit prompt either. The skill commits and prints one line: "Committing to `feat/favorite-reports`, this feature's branch: `feat(favorite-reports): add spec and dependencies`".

### Why this example matters

The simplest path: 5 questions, 1 draft, 1 approval. No back-and-forth, no decomposition signal. Most small features look like this. The flow model is not offered: starring a report is one action, not a journey of 3 or more steps. The scenarios step is an offer, not a gate: declining seed data costs nothing, and the `seed-data` argument picks it up later without redoing the spec.

---

## Feature with cross-feature dependencies

A new feature that needs to coordinate with existing features. The skill notices the dependency and populates `dependencies.md` bidirectionally.

### Setup

User wants to add **scheduled reports** — recurring auto-generated reports delivered via email. The codebase already has a `notification-system` feature (shipped) and an `email-templates` feature (in-progress).

### Invocation

```
/myspec:feature-spec scheduled-reports
```

### Skill flow

The skill reads `index.yaml`, sees `notification-system: complete` and `email-templates: in-progress`. Notes both as **likely dependencies**. After scope questions:

> Two questions about cross-feature integration:
>
> - This feature delivers reports via email. Does it call into `notification-system` to send, or does it implement its own delivery?
> - Reports use templating. Does it use the templates from `email-templates`, or its own format?

**User**: yes use notification-system; reuse email-templates rendering.

The skill drafts:

**spec.md** — frontmatter `priority: P1`, plus an explicit assumption in Open Questions:

```markdown
## Open Questions

- Confirmed: scheduled-reports calls `notification-system` for delivery; falls under the queued-notification SLA (up to 60s deferred).
- `email-templates` must support the "scheduled-report" template variant before this feature ships.
```

**dependencies.md**:

```markdown
---
title: "Scheduled Reports Dependencies"
created: 2026-04-30
---

# Dependencies: scheduled-reports

## Feature Dependencies

- `notification-system` — used for queued email delivery. Hard dependency.
- `email-templates` — provides the report email template. Hard dependency. Note: `email-templates` is currently in-progress; this feature blocks on its completion.

## Dependent Features

None.

## External Dependencies

- `cron-parser` (npm) — to validate cadence presets server-side.
```

**Manifest entry**:

```yaml
- name: scheduled-reports
  title: "Scheduled Reports"
  status: draft
  phase: 1
  priority: P1
  depends-on: [notification-system, email-templates]
```

The skill **also asks the user**:

> Should I update `notification-system/dependencies.md` and `email-templates/dependencies.md` to add scheduled-reports as a dependent feature?

**User**: yes.

The skill edits the bidirectional links so `notification-system/dependencies.md` now lists `scheduled-reports` under "Dependent Features."

### User confirms

```
approved
```

### Result

Three files modified: new `scheduled-reports/{spec.md, dependencies.md}` written; existing `notification-system/dependencies.md` and `email-templates/dependencies.md` updated.

### Why this example matters

- **Bidirectional dependency links** — the skill's verification checklist requires consistency, so it asks before editing the upstream features. Without this, the manifest drifts immediately.
- **Surfacing in-progress dependencies** — flagging that `email-templates` is in-progress is what stops the user from approving and immediately starting tech-spec for a feature that can't ship yet.
- **Open Questions is load-bearing** — it captures the assumed contracts (60s delivery SLA, template variant must exist) that `cross-spec-validation` will later check.

---

## Skill recommends decomposing first

The user describes a feature that's actually three features in a trench coat. The skill notices and routes to `feature-decompose` rather than producing one bloated spec.

### Setup

User says: *"Add team workspaces — multi-tenant orgs, user roles, billing per workspace, workspace-level audit logs, and a workspace switcher in the header."*

### Invocation

```
/myspec:feature-spec team-workspaces
```

### Skill flow

The skill scopes the request and notices five distinct capability areas: tenancy/data model, RBAC, billing, audit logs, UI switcher. Each could be its own spec. Before drafting, the skill flags it:

> Heads up — what you described looks like multiple distinct capabilities:
>
> 1. Tenancy / data model (workspace entity, scoping)
> 2. Role-based permissions
> 3. Per-workspace billing
> 4. Audit logs
> 5. Workspace switcher UI
>
> A single spec covering all five would be hard to review and would produce a tech-spec with 25+ implementation steps (above the recommended ceiling).
>
> Two paths:
>
> - **A) Single umbrella spec** — write one `team-workspaces/spec.md` now, then immediately decompose with `/myspec:feature-decompose team-workspaces`. The umbrella doc captures the cross-cutting goals; sub-features carry the per-area specs.
> - **B) Stop here** — pick the foundational capability first (likely tenancy/data model), spec just that, ship it, then add the rest as separate features.
>
> Which would you like?

**User**: option A — write the umbrella, then decompose.

### Skill flow (continued)

The skill writes a deliberately thin umbrella spec — Overview, cross-cutting Goals, a placeholder Sub-Features table, and a single sentence per capability area. **No detailed user stories or acceptance criteria** at this level — those live in the sub-feature specs after decomposition.

Frontmatter:

```yaml
status: draft
phase: 1
priority: P0
spec_version: 1
note: "Umbrella spec; decompose before tech-spec phase."
```

`dependencies.md` is also umbrella-level — captures dependencies that apply to all sub-features.

### Result

Umbrella `spec.md` + `dependencies.md` written. The skill's hand-off line:

> **Next:** `/myspec:feature-decompose team-workspaces` — split this into per-capability sub-features before any tech-spec work.

### Why this example matters

- **Routing, not just authoring** — when the skill recognizes a poor fit, it offers a different path instead of plowing ahead. Saves the user from a 30-criterion spec that no human will read.
- **The umbrella pattern** is intentional: keeps the cross-cutting context in one place, defers the per-capability detail until decomposition. See [flows/feature-decomposition.md](../flows/feature-decomposition.md) for the rest of this pipeline.
- **Spec scope is detected from input shape**, not feature size. A small feature with 10 acceptance criteria is fine. A feature with 5 distinct capability areas is the trigger for decomposition.

---

## Auto-review on — the user sees a reviewed draft

The user wants the review done before they read the spec.

### Invocation

```
/myspec:feature-spec invoice-reminders --review
```

`--review` answers the auto-review question for the spec and its tech-spec, so Step 1 asks only about the concept.

### Skill flow

The skill drafts `spec.md` and `dependencies.md` as usual, then runs `/myspec:feature-spec-review invoice-reminders --from-author` instead of showing them. The review dispatches a reviewer subagent with the file paths only. It never sees the conversation, so it reads the spec the way the tech-spec author will. It returns:

```markdown
| Severity | Dimension | Issue | File | Line(s) | Finding |
|----------|-----------|-------|------|---------|---------|
| High | Completeness | Question: who may turn reminders off? | spec.md | 21 | REQ-001 says "the user". The app has owners and accountants, and the spec does not say if both may do it |
| High | Completeness | No failure state | spec.md | 22-30 | Nothing says what happens when the reminder email bounces |
| Medium | Testability | REQ-002 has no acceptance criterion | spec.md | 24 | REQ-002 sends the second reminder on the due date, but no AC checks it |
| Low | Clarity | Typo | spec.md | 14 | "remider" in Goals |
```

The first finding comes from the reviewer's first pass. Before it checks the form of the spec, it reads the spec as the person who has to build it and lists what it would still have to ask. The fix is a question with answers, not a diff: only the owner (recommended), or the owner and the accountant. The user can also decide later: the question then goes into Open Questions with the recommended answer as its default.

The Low fix is a typo, so it is `[auto-fix]` and is applied at once. The Medium fix is `[auto-fix]` too: REQ-002 already says what must happen, and the new criterion only checks it. A fix that picked a behavior the spec leaves open would wait for the user. Both High fixes change the requirements, so they are `[requires confirmation]`:

> **Which fixes should I apply?** "All" also takes the recommended answer to 1 open question: only the owner may turn reminders off. All (Recommended) / Critical+High / Individually / None

**User**: All.

The new requirements changed the spec's meaning, so the reviewer runs once more with the first findings attached. It finds nothing new. The review lists the criterion it added on its own ("AC-6, settled by REQ-002; say so to undo it"), then asks one question for the approval and the next stage, the user picks "Approve, then `/myspec:cross-spec-validation`" (Recommended), and control returns to `feature-spec` for the scenarios offer and the commit. The cross-spec check then starts with no further question.

### Result

One gate instead of two: the user read the spec once, after the review, and approved it in the same sitting. The answer also named the next stage, so there is no separate "what's next?" question after the commit.

### Why this example matters

The review is opt-in per run. A small spec the user wants to read first takes "No" and keeps the old two-step flow. When it runs, it runs in a subagent: a reviewer that shares the author's context reads the spec as the author meant it and misses what the page leaves out.

---

## Completing a brief after mockups

The spec already exists as a brief, and the mockups are done.

### Setup

`/myspec:feature-requirements accountant-access` wrote `spec.md` with `stage: brief`: four one-line requirements and tagged open questions ([feature-requirements examples](feature-requirements.md)). Then `/myspec:feature-mockup` built three mockups that trace to the REQ IDs. Picks made while iterating were appended as `[decision] ... (user)` lines.

### Invocation

```
/myspec:feature-spec accountant-access
```

### Skill flow

The skill sees `stage: brief` and completes the file in place instead of creating a new one. It reads the brief and every mockup with its states.

**Example mapping.** Each mockup state is an example, examples group under a rule, and each rule becomes an acceptance criterion with its origin:

```markdown
- [ ] AC-3: An accountant with no invoices shared yet sees who invited them and an explanation (mockup: AccountantInvoices / empty)
- [ ] AC-7: A revoked accountant's next request is refused and they see a signed-out page (no UI)
```

REQ-001 to REQ-004 keep their IDs and are expanded into testable requirements.

**What mockups miss.** The checklist finds what no screen showed: an invite email that bounces, an invite link opened after it expired, an audit entry when access is revoked, and the export of 10,000 invoices. Two become ACs. Offline use is marked N/A ("web only, same as the rest of the app"). One becomes an open question with a default, after one question to the user.

**Trace both ways.** Every AC names its mockup state or `no UI`. One mockup state, a "resend invite" button, maps to no AC, so the summary lists it as possible scope creep for the user to keep (add an AC) or drop from the mockup.

**Open Questions.** The `[decision]` lines are folded into requirements. The one `[open]` line left is rewritten in the plain template form.

The skill removes `stage: brief`, keeps `status: draft`, writes `dependencies.md`, and updates the existing manifest entry instead of adding a second one. Then it continues as usual: review, scenarios offer, commit question.

### Why this example matters

Mockups came before the full spec, and the spec did not need a rewrite after them. The brief and the finished spec are one file, so a change made by hand between the two stages is not lost. The checklist covers what screens never show: errors, permissions, data rules and side effects.

---

## Flow model for a multi-step workflow

An approved spec describes a journey with several steps and a branch. The skill offers the flow model, and writing it finds two gaps that the spec left open.

### Setup

`ai/features/grant-application/spec.md` is approved. Applicants check eligibility, give contact and project details, review their answers and submit. A reviewer then approves or rejects the application, and a rejected applicant can edit and resubmit. `scenarios.md` exists.

### Invocation

```
/myspec:feature-spec grant-application flow
```

The same offer appears in Step 6 of the full workflow, because the spec has a journey of 5 steps, a branch (eligibility) and a hand-off (the reviewer).

### Skill flow

The skill reads the spec and `scenarios.md`, then writes `flow.yml`:

- **Fields.** 7 fields, each with a `why`. `organisation-size` has no reason in the spec and no step that uses it, so it goes in `open-questions` instead of the field list.
- **Steps.** `eligibility`, `contact`, `project`, `equipment-details` (collects `budget`, reached only for equipment grants), `review`, `waiting-for-decision` (a `wait` step for the reviewer), and 3 `end` steps: `approved`, `not-eligible` and `withdrawn`.
- **Transitions.** Back from every step before review and from review itself, `change` from review to each step it summarises with `returns: review`, `submit` with `once: true`, and `submit-failed` back to review. The eligibility and grant-type branches each end with `guard: else`.

The checklist finds 2 gaps:

1. The `rejected` decision has no step. Scenario "Applicant resubmits after rejection" needs one, so the path does not exist yet.
2. The review step uses `budget` on every path, but only `equipment-details` collects it. On the travel path (`project` → `review`) it is never collected.

Neither gap is filled in by guesswork. Both go in `open-questions`, and the skill names them:

> `flow.yml` written. 2 gaps change the spec: (1) no step for a rejected application, although the resubmit scenario needs one; (2) `budget` is shown on review but only collected for equipment grants. Amend spec.md, then rerun `/myspec:feature-spec-review grant-application`.

### Result

`flow.yml` written. spec.md is not touched. The commit prompt names only `flow.yml`, with the message `docs(grant-application): add flow model`.

### Why this example matters

Both gaps would have reached the mockups and the code: a rejected applicant with nowhere to go, and a review page with an empty budget row. Writing the flow model walks every path once, at the stage where fixing the spec is cheapest.
