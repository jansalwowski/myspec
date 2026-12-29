---
name: "feature-update"
description: "Use when an implemented feature needs changed requirements, or scope changes mid-plan; edits spec.md, tech-spec.md and an active plan in place. Keywords: change feature, extend feature, scope change. Do NOT use for new features (feature-spec)."
tags: [feature, specification, modification, workflow]
---

# Feature Update

Modify an existing feature's spec and technical design to reflect new or changed requirements.

**Core principle:** Edit, don't recreate. Only the affected sections change — existing content stays intact. Within an affected section, replace what the change supersedes rather than annotating it: tech-spec.md stays current-state, and the delta goes to `CHANGELOG.md`.

**Announce at start:** "I'm using the feature-update skill to modify the {feature} feature."

## Prerequisites

- `${aiDir}/features/{feature}/spec.md` must exist
- `${aiDir}/features/{feature}/tech-spec.md` must exist. The exception is a feature built with `feature-quick`: spec.md has `route: quick` and there is no tech-spec.md. Then:
  - The change fits "When it applies" in [`feature-quick`](../feature-quick/SKILL.md#when-it-applies): say so and invoke `/myspec:feature-quick` instead.
  - It does not: update spec.md only. Skip Step 4 and every tech-spec.md line below, and take the substantive path in Step 6. The stage after the spec review is `/myspec:feature-tech-spec`, which designs the change against the code that exists.

## Workflow

### Step 1: Read Current State

Load all existing context:
- Read `${aiDir}/features/{feature}/spec.md` — note current `spec_version`, requirements, acceptance criteria
- Read `${aiDir}/features/{feature}/tech-spec.md` — note current `based_on_spec_version`, implementation steps, file inventory
- If `${aiDir}/features/{feature}/CHANGELOG.md` exists, read it — understand what was previously implemented
- If `${aiDir}/features/{feature}/plans/` exists, check the most recent archived plan — understand what the last iteration built
- If `${aiDir}/features/{feature}/implementation-plan.md` exists, a plan is still active: read [mid-plan.md](mid-plan.md) now and follow it (its `<plugin lib>` is `${CLAUDE_PLUGIN_ROOT}/lib`). It updates the plan together with the two documents and replaces Steps 5 and 6

### Step 2: Understand the Change

Ask the user what is changing. Gather:
- What new behavior or requirement is being added?
- What existing behavior is being changed or removed?
- Are there constraints (performance, compatibility, scope)?

Steps 3 and 4 draft the changes without writing any file. Step 5 writes them only on "Apply", so "Cancel" leaves every file as it was.

### Step 3: Draft `spec.md` changes

Change only the sections affected by the change. Do not touch unrelated sections. The sections, requirement IDs and acceptance-criteria format are the ones in [`_shared/spec-template.md`](../_shared/spec-template.md#specmd), which `feature-spec-review` checks against.

Changes to make:
- **Add** new requirements under the next free `REQ-` ID, and user stories for new behavior; an ID is never reused
- **Modify** existing requirements if behavior is changing
- **Remove** requirements if behavior is being dropped (or mark as out of scope)
- **Update** Acceptance Criteria to match the new expected behavior, new criteria under the next free `AC-` ID
- **Update** Out of Scope if relevant
- **Increment** `spec_version` by 1 in the frontmatter
- **Update** `last_updated` to today
- **Update** `status` back to `draft` if previously `approved` (change requires re-approval)

### Step 4: Draft `tech-spec.md` changes

Change only the sections affected by the change. tech-spec.md describes the design in force, so a superseded decision, step, or passage is rewritten or deleted — never kept with a "superseded" note. Stacked versions are how a tech-spec grows into a log that contradicts the code.

Changes to make:
- **Update** Architecture section if the approach changes
- **Replace** Implementation Steps with the numbered outline for this version's work only, no checkboxes. The previous outline is preserved in the archived plan under `plans/`, and `feature-plan` maps every listed step to a task, so shipped steps left in place get planned again. A feature never planned (no plan in `plans/`, no `implementation-plan.md`) has shipped nothing: edit its outline in place instead
- **Update** Key Interfaces / Types for new or changed types
- **Update** Database Changes if schema changes are needed
- **Update** API Schema if the API surface changes
- **Update** File Inventory — add new files, update actions on changed files, mark files this change removes as `Delete` (`feature-complete` drops the row once the file is gone)
- **Replace** a Decisions entry the change overturns with the decision now in force; **add** a new entry (ADR format) for a new architectural choice
- **Update** `based_on_spec_version` to match the new `spec_version` from spec.md
- **Update** `last_updated` to today
- **Update** `status` to `draft` (requires review before implementation)

Draft the delta row for `${aiDir}/features/{feature}/CHANGELOG.md` — it is where the replaced content stays findable. If the file is missing, "Apply" creates it with the frontmatter and table header that `feature-complete` uses (`title`, `type: changelog`, `created`; `| Date | Plan | Summary | Status |`): `validate-frontmatter.sh` blocks a file without frontmatter. The row goes first under the table header, never above the frontmatter:
`| {date} | spec v{new spec_version} | {requirements added/changed/removed; decisions and steps replaced, naming what they replaced} | updated |`

### Step 5: Present Diff Summary

Do NOT show the full documents. Show only:
- Which sections in spec.md changed, and what changed in them (1-2 lines each)
- Which sections in tech-spec.md changed, and what changed in them (1-2 lines each)
- The new `spec_version` value
- The `CHANGELOG.md` row

Call `AskUserQuestion` so the choice is selectable:

```
question: "Do the proposed changes look correct?"
header:   "Confirm update"
options:
  - "Apply"   → write the spec.md, tech-spec.md and CHANGELOG.md changes, then continue to Step 6
  - "Revise"  → describe what to adjust
  - "Cancel"  → discard the drafts; no file was written
```

Ask where to write in the same call, unless this session already answered the isolation prompt. Run `"${CLAUDE_PLUGIN_ROOT}/lib/git-state.sh" {feature}` ([`_shared/git-helpers.md`](../_shared/git-helpers.md)). When HEAD is one the isolation hook guards (detached, the default branch, or an `isolation.protectedBranches` branch), add a second question: "Where should the update be written?", header "Isolation", options "develop" (edit this checkout) and "Worktree" (a linked worktree, PR at the end). Mark one `(Recommended)` from the heuristic in `${aiDir}/work-isolation.md`, as the hook asks: a doc-only update usually fits `develop`, a change that will lead to code across several files `Worktree`. On "Apply", write the first file at its usual path in this checkout: the hook blocks it once, and only its message carries the session id. Record the person's answer with the command that message names, without asking again (procedure: `${aiDir}/work-isolation.md`). When the agent recorded `develop` for a small change in this request, no block comes: record the answer before the first write, with the session id of the earlier block. After "develop", write the file again. After "Worktree", create the worktree as that procedure says, record it with its path, and write every draft there.

### Step 6: Re-approve & Hand Off

"Apply" set both docs to `status: draft`, and `/myspec:feature-plan`'s prerequisites require an approved spec — routing there without re-approval deadlocks. Resolve status first:

- **Small update** (wording only, in both docs: no `REQ-` or `AC-` added, removed or changed in what it requires, and no change to scope or design): check whether another spec exists, per [`_shared/cross-spec-offer.md`](../_shared/cross-spec-offer.md), then ask for the approval and the next stage in one question:

  ```
  question: "Changes are minor. Re-approve spec.md and tech-spec.md, and what next?"
  header:   "Re-approve"
  options:
    - "Re-approve, then /myspec:cross-spec-validation"  → only when another spec exists, and then (Recommended): updates often break other specs
    - "Re-approve, then /myspec:feature-plan"           → implementation planning; (Recommended) when no other spec exists
    - "Re-approve and stop here"                        → the approved docs wait for the next stage
    - "Keep as draft, review first"                     → start /myspec:feature-spec-review
  ```

  On a "Re-approve" answer, set `status: approved` in both. Then invoke the named skill, with no second question.
- **Substantive update** (any other change, however small the user called it: an added, removed or changed `REQ-` or `AC-`, new scope, changed interfaces): invoke `/myspec:feature-spec-review` without asking, and say so in one line: "Starting the spec review: this update changes requirements, and planning needs approved docs." Its approval question offers the cross-spec check and the tech-spec review; the reviews own the `draft → approved` transition. When the user asked to stop after the update, do not start it: name it as the next step.

**Autopilot** ([`_shared/autopilot.md`](../_shared/autopilot.md)): take the substantive path for every update, because autopilot never re-approves directly. The review and the stages after it hand over to each other by their recommended options; do not run a sequence of your own here.

Note: `/myspec:feature-plan` will create a new `implementation-plan.md`. The previous plan (if any) has already been archived to `plans/` by `/myspec:feature-complete`.

## Rules

- Never rewrite sections that aren't affected by the change
- Replace superseded content in tech-spec.md; never annotate it "superseded" and keep both
- Never reset requirements that are still valid
- Always increment `spec_version` — even for small changes
- Keep `based_on_spec_version` in sync with `spec_version` after every update
- No implementation details in spec.md (no file paths, class names, SQL)

## Verification Checklist

With an active plan, mid-plan.md's checklist replaces the status and Implementation Steps lines here.

- [ ] `spec_version` incremented in spec.md frontmatter
- [ ] `based_on_spec_version` in tech-spec.md matches new `spec_version`
- [ ] `last_updated` updated in both files
- [ ] `status: draft` set in both files when Step 5 applied the drafts; re-approval resolved in Step 6 (direct for small updates, via review skills for substantive ones and for every update under autopilot)
- [ ] Only affected sections were modified (no unrelated changes)
- [ ] New acceptance criteria added for any new requirements
- [ ] File Inventory in tech-spec.md updated for new/changed files
- [ ] Implementation Steps holds only this version's work; no `superseded` markers or checkboxes left in tech-spec.md
- [ ] `CHANGELOG.md` has an `updated` row naming what was replaced
- [ ] Run project documentation audit command if configured

## Integration

**Replaces:** Manually editing spec.md and tech-spec.md for existing feature modifications
**Suggests:** `/myspec:cross-spec-validation` — validate updated spec against related specs, only when another spec exists (`_shared/cross-spec-offer.md`) *(user chooses)*
**Called by:** `/myspec:feature-implement`, for a scope change in the middle of a plan
**Next:** `/myspec:feature-plan` — create execution-ready implementation plan for the changes; with an active plan, `/myspec:feature-implement`
**Related:** `/myspec:feature-spec-review`, `/myspec:feature-tech-spec-review` — optionally review updated docs before planning
