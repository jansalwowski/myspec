---
name: "feature-spec"
description: "Use when starting a new feature: requirements, user stories, acceptance criteria; `scenarios` / `seed-data` / `flow` revisit a spec. Keywords: new feature, test scenarios, seed data, flow model. Do NOT use for tech design (feature-tech-spec)."
tags: [feature, specification, planning, documentation]
---

# Feature Spec

## Arguments

- `/myspec:feature-spec {feature}` — the full workflow below.
- `/myspec:feature-spec {feature} scenarios`, `… seed-data` or `… flow` — a revisit of an existing feature. Parse this before anything else: when the second argument is one of these, `${aiDir}/features/{feature}/spec.md` must already exist (if it does not, stop and say so — the full workflow creates it); skip to Step 6, do only the named part, and never re-create or rewrite spec.md, dependencies.md or the manifest entry. Then Step 7 for the new file only.
- `--review` / `--no-review` — answers Step 1's auto-review question in advance, for this spec and its tech-spec.
- Completion mode: when `${aiDir}/features/{feature}/spec.md` already exists with `stage: brief` in its frontmatter (written by `/myspec:feature-requirements`), the full workflow completes that file in place instead of creating it (Step 2). Detect it before Step 1. The `scenarios` / `seed-data` / `flow` routes above are unchanged, and they refuse a brief-stage spec: it has no acceptance criteria yet, so say so and offer completion.

## Workflow

1. **Gather Information**
   - Ask the user about the feature concept. In completion mode the brief and its mockups are the concept: ask only what they leave open
   - Identify dependencies from `${aiDir}/features/index.yaml`
   - Check for related existing features
   - Send time boundaries to the user: when a rule turns on a date or time (when something becomes overdue or expires, whether a range end is inclusive, end of day or an exact instant, which time zone "today" is in), ask it with the concept questions, under the 4-question limit in the next bullet. When questions are not possible (the user said not to ask, or autopilot), Step 2 lists it in Open Questions: the question, the default the spec uses, and the stage that resolves it. Never fix it silently inside a requirement
   - Ask once whether to review each draft as soon as it is written (the answer also covers this feature's tech-spec: `feature-tech-spec` does not ask again), in the same `AskUserQuestion` call as the concept questions when it has room (a call takes at most 4 questions; otherwise ask it in its own call), unless `--review` / `--no-review` already answered it. Not every spec needs a review before the user reads it, so the user decides per feature:
     ```
     question: "Run the review automatically once each draft is written (this spec, and its tech-spec later)?"
     header:   "Auto-review"
     options:
       - "Yes, review before showing me (Recommended)" → Step 5 runs feature-spec-review in a subagent, you see the reviewed draft
       - "No, show me the draft first"                  → Step 5 presents the draft; review stays a separate step
     ```
     Under autopilot ([`_shared/autopilot.md`](../_shared/autopilot.md)) take the recommended option. When the request already says to review the draft before showing it, take "Yes". When the user only asked for the draft without questions, take "No" and say so in one line: they plan to read it first.

2. **Create Spec Document**
   Create `${aiDir}/features/{feature-name}/spec.md` with the frontmatter, sections, requirement IDs and acceptance-criteria format in [`_shared/spec-template.md`](../_shared/spec-template.md#specmd). `feature-spec-review` checks against the same file.
   In completion mode, complete the brief-stage spec.md in place per [references/complete-brief.md](references/complete-brief.md): acceptance criteria from the mockup states, the "what mockups miss" checklist, an AC-to-mockup trace both ways, then `stage: brief` removed.

3. **Create Dependencies Document**
   Create `${aiDir}/features/{feature-name}/dependencies.md` with the headings in [`_shared/spec-template.md`](../_shared/spec-template.md#dependenciesmd), and a reason for each dependency. Start the file with frontmatter that holds `title:` and `created:`: the frontmatter hook denies a doc under `${aiDir}/` that has no frontmatter block.

4. **Update Feature Manifest**
   Add entry to `${aiDir}/features/index.yaml` (in completion mode the brief already added it: update its fields, never add a second entry):
```yaml
- name: {feature-name}
  title: "{Feature Title}"
  status: draft
  phase: 1
  priority: P{0|1|2|3}
  depends-on: [{dependencies}]
```

5. **Present for Review**
   - **Auto-review off:** show the created documents and ask for approval.
   - **Auto-review on:** invoke `/myspec:feature-spec-review {feature} --from-author` before showing anything. Its reviewer subagent gets only the file paths, never this conversation. Its gates replace this step's approval: the user sees the findings with `[auto-fix]` fixes applied and listed, decides the `[requires confirmation]` fixes, and answers one question: approve the spec, and what next. Keep that next stage for the hand-off. Then continue here: Step 6 when the spec is now approved, otherwise Step 7, and the hand-off names the open findings to resolve before rerunning `/myspec:feature-spec-review`.

6. **Offer Scenarios, Seed Data and Flow Model** [OPTIONAL]
   Once the spec is approved, offer them; the user may take any, all or
   none, and can come back later with the `scenarios` / `seed-data` / `flow` argument
   (see Arguments). On the argument route, do only the named part, no offer.
   - `scenarios.md`: Gherkin scenarios, per [references/scenarios.md](references/scenarios.md)
   - `seed.json`: test data matching the model and the scenarios, per [references/seed-data.md](references/seed-data.md) (needs `scenarios.md`)
   - `flow.yml`: steps, transitions and the fields each step collects and uses, per [references/flow.md](references/flow.md). Offer it only when the spec describes a bigger workflow ([When it applies](references/flow.md#when-it-applies)); otherwise leave it out of the offer. Write it after `scenarios.md` when both are taken.

7. **Commit Decision**
   Prompt the user about committing the spec. **Why:** uncommitted spec files
   dangle on the current branch by the time `/myspec:feature-implement` runs.

   Run `"${CLAUDE_PLUGIN_ROOT}/lib/git-state.sh" {name}` once for the default
   branch, `HEAD`, working-tree state and whether `feat/{name}` exists, and mark
   the `(Recommended)` option from it (REQUIRED reference:
   [`_shared/git-helpers.md`](../_shared/git-helpers.md)).

   In a session that answered `develop` at the isolation prompt, ask nothing
   and commit nothing: follow [Develop mode](../_shared/git-helpers.md#develop-mode).
   When the branch is [already decided](../_shared/git-helpers.md#ask-where-once),
   commit there without asking and say so in one line.
   Otherwise call `AskUserQuestion` with:

   ```
   question: "The spec is uncommitted. Where should it go? (message: {draft})"
   header:   "Commit spec"
   options:
     - "Commit to {HEAD}"           → (not on a detached HEAD) stage spec.md, dependencies.md, index.yaml,
                                       plus scenarios.md / seed.json / flow.yml when written,
                                       on the current branch
     - "New branch feat/{name}"     → create feat/{name}, switch, then commit
     - "Leave uncommitted"          → skip; user will commit manually
   ```

   - In the main checkout (`git-state.sh` printed `checkout: main`), the guard
     blocks switching: offer "Worktree feat/{name}" in place of "New branch"
     ([new branch from the main checkout](../_shared/git-helpers.md#main-checkout)).
   - Order options so the recommended one is first with `(Recommended)` appended.
   - Default commit message: `feat({name}): add spec and dependencies`
     — the draft is part of the question, never a second question.
   - If working tree has unrelated dirty changes: warn and stage only the spec
     files explicitly (no `git add -A`).
   - If user picks "New branch" and `git-state.sh` printed `branch: exists`:
     offer checkout vs. a numeric suffix (`feat/{name}-2`).
   - On the argument route (spec already committed), the question names the
     file actually produced ("scenarios.md is uncommitted. Where should it
     go?"), the stage list is that file only, and the default message is
     `docs({name}): add scenarios`, `docs({name}): add seed data` or `docs({name}): add flow model`.

## Rules
- Use kebab-case for feature directory name
- Ensure bidirectional dependency links are consistent

## Verification Checklist

- [ ] `${aiDir}/features/{feature}/spec.md` created with valid YAML frontmatter
- [ ] Completion mode: the brief-stage file was completed in place, kept its REQ IDs, every AC names its mockup state or `no UI`, and `stage: brief` is gone
- [ ] `status: draft` field present in frontmatter (`approved` only when the auto-review passed and the user said yes)
- [ ] Auto-review question asked or answered by argument (Step 1); when on, feature-spec-review ran with `--from-author`
- [ ] spec.md and dependencies.md match `_shared/spec-template.md`: every required section, `REQ-001` requirement IDs, `- [ ] AC-1:` acceptance criteria, the three dependencies headings
- [ ] Every date or time boundary and time-zone basis in a requirement was asked, or is an Open Questions line with the question, its default and the stage that resolves it
- [ ] Entry added to `${aiDir}/features/index.yaml`
- [ ] No implementation details in spec (no file paths, class names, SQL, code)
- [ ] Run project documentation audit command if configured
- [ ] Scenarios and seed data offered (Step 6), and the flow model offered only for a bigger workflow; any file written passes its reference checklist
- [ ] `flow.yml`, when written: every gap is in `open-questions` and was named to the user, and spec.md was not edited by that step
- [ ] Commit decision asked once, or taken from the branch already decided for this feature and said in one line (Step 7); on the argument route it names and stages only the new file, and spec.md, dependencies.md and the manifest entry are untouched

## Integration

**Next** [REQUIRED — owns the draft → approved transition]: `/myspec:feature-spec-review` — validate spec before proceeding to technical design. When the auto-review already approved the spec, start the stage the user chose in its approval question, after the commit decision, with one line that says so and no new question; "Approve and stop here" or "Keep as draft" ends the run
**Next (large features)** [OPTIONAL]: `/myspec:feature-decompose` — split into sub-features before feature-spec-review
**Called after** [OPTIONAL]: `/myspec:feature-requirements` (the brief) and `/myspec:feature-mockup`, for completion mode
