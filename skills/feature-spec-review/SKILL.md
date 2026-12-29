---
name: feature-spec-review
description: "Use when asked to review, critique or find problems in a feature's spec.md or requirements: completeness, consistency, testability, scope. Do NOT use for tech-spec.md (feature-tech-spec-review)."
tags: [feature, specification, validation, critical-thinking]
---

# Feature Spec Review

**Autopilot:** when the user opted in, answer this skill's gates per [`_shared/autopilot.md`](../_shared/autopilot.md).

## Arguments

- `/myspec:feature-spec-review {feature}`: the workflow below.
- `--from-author`: `feature-spec` runs this review right after writing the spec. Step 9 returns the chosen next stage to `feature-spec` instead of starting it.

## Brief-Stage Spec

Before dispatching, read spec.md's frontmatter. With `stage: brief` it is a brief from `/myspec:feature-requirements`: User Stories and Acceptance Criteria are missing on purpose, not defects. Say so in one line and call `AskUserQuestion`:

```
question: "spec.md is still a brief. What should happen?"
header:   "Brief"
options:
  - "Complete it first (Recommended)" → stop here; run /myspec:feature-spec {feature}, which completes the brief in place
  - "Light brief check"               → dispatch the reviewer as below; reviewer.md checks the brief shape only
```

Never approve a brief-stage spec: Step 9 skips the approval question and names `/myspec:feature-spec {feature}` as the next step.

## Independent Reviewer

Steps 1–6 are in [reviewer.md](reviewer.md) and run in a fresh subagent, so the review never reads the spec with the context of whoever wrote it. Dispatch it per [`_shared/spec-reviewer-prompt.md`](../_shared/spec-reviewer-prompt.md), with `[REVIEWER_PATH]` set to `${CLAUDE_PLUGIN_ROOT}/skills/feature-spec-review/reviewer.md`. Show the findings table and fix proposals it returns as they came back, then continue at Step 7. When the Agent tool is not available or the dispatch fails, read that file, run Steps 1–6 yourself and say so in one line.

## Workflow

Steps 1–6 (load context, builder's questions, structure, review dimensions with the dependency cross-check, findings, fix proposals) run in the reviewer, per [reviewer.md](reviewer.md).

7. **Wait for Confirmation**
   - Call `AskUserQuestion` so options are selectable — never render a plain bulleted list:
     ```
     question: "Which fixes should I apply?"
     header:   "Apply fixes"
     options:
       - "All"            → apply every proposed fix
       - "Critical+High"  → apply Critical and High severities only
       - "Individually"   → pick fixes one at a time
       - "None"           → apply none of these; `[auto-fix]` changes stay unless the user undoes them
     ```
   - Order options so the recommended choice is first with `(Recommended)` appended.
   - `[auto-fix]` proposals, as defined in [review-output.md](../_shared/review-output.md#tagging-and-application-rules): apply immediately without asking. The question covers only `[requires confirmation]` proposals; with none, skip it.
   - **Builder's questions** (Issue starts with `Question:`) offer answers instead of a diff:
     - Write each one into the question's text with its recommended answer, so nobody accepts a decision unseen. "All" takes the recommended answers, "Critical+High" only those of High questions, and "Individually" also offers "Decide later".
     - An answer that the user gives or accepts becomes a requirement or a changed line. First compare it with every requirement and criterion it touches. When they conflict, change both, or ask when the user's answer does not say which one wins.
     - "Decide later", and every question under autopilot, goes into Open Questions with the recommended answer as its default and the stage that resolves it. A decision that the user never saw is never written as a requirement.
     - Either way the finding is closed once spec.md holds the answer or the default without a conflict, in the second round too.
   - **Anything touching requirements, scope, or acceptance criteria** is `[requires confirmation]`: do NOT proceed without explicit approval. Spec content is the user's product intent. The one exception is a settled `[auto-fix]`, for example an added acceptance criterion that tests a requirement as written.

8. **Execute Changes**
   - Apply auto-fixes and approved fixes to spec.md and/or dependencies.md
   - Increment `spec_version` in spec.md frontmatter
   - Update `last_updated` date in frontmatter (that is the field's name — do not add an `updated` field)
   - When an applied fix addressed a Critical or High finding, or changed requirements, scope or acceptance criteria (a settled `[auto-fix]` included), with or without `--from-author`: dispatch the reviewer once more before Step 9, with `[PRIOR_FINDINGS]` filled, and take its findings through Steps 7–8, without incrementing `spec_version` a second time: one review run is one version. In this round, ask about settled fixes too, per review-output.md, and when no Critical or High finding is open, put the fixes question and Step 9's approval in one `AskUserQuestion` call. There is no third round: what it leaves open is listed in Step 9, and a fix for a Critical or High finding applied in that round is unverified, so Step 9 counts that finding as open. Builder's questions are the exception (Step 7).

9. **Approve & Next Step**
   - Show changes made (file paths, sections affected), and list the settled fixes applied without a question, per review-output.md
   - List remaining issues (if any)
   - If remaining Critical/High issues → recommend addressing those first; spec stays `status: draft`
   - On a brief-stage spec, stop after the list: no approval question, and the next step is `/myspec:feature-spec {feature}`.
   - If no Critical/High remain, check whether another spec exists, per [`_shared/cross-spec-offer.md`](../_shared/cross-spec-offer.md), then ask for the approval and the next stage in one question:
     ```
     question: "Review passed. Approve spec.md, and what next?"
     header:   "Approve"
     options:
       - "Approve, then /myspec:cross-spec-validation"  → check against related specs first; only when another spec exists, and then (Recommended)
       - "Approve, then {design stage}"                  → (Recommended) when no other spec exists
       - "Approve and stop here"                        → the approved spec waits for the next stage
       - "Keep as draft"                                → no status change, end the run
     ```
     `{design stage}` is the skill that [The design stage](../_shared/cross-spec-offer.md#the-design-stage) names for the feature: `/myspec:feature-tech-spec` for a new one.
   - On an "Approve" answer, set `status: approved` in spec.md frontmatter. This is the transition `feature-tech-spec` and `feature-plan` gate on (see the Status State Machine in `.claude/rules/feature-docs.md`). Then invoke the named skill, with one line that says so and no second question.
   - With `--from-author`, ask the same question, but do not start the next stage: return to `feature-spec` with the answer, which starts it after its commit decision.

## Verification Checklist

After running the skill:

- [ ] Steps 1–6 ran in a reviewer subagent given only the paths, or the fallback was announced
- [ ] The returned findings cover reviewer.md's checks, with severity, file and line, and a diff-format fix for each
- [ ] `[auto-fix]` fixes applied without asking
- [ ] User confirmation was requested before every `[requires confirmation]` change
- [ ] Settled fixes were listed, each with the line that settles it, before the approval question
- [ ] If changes were made: spec_version was incremented
- [ ] If changes were made: `last_updated` was set to today
- [ ] A fix that addressed a Critical or High finding, or changed requirements, scope or acceptance criteria, got one re-review round before the approval question; one applied in that round left its finding open, unless it was a builder's question closed per Step 7
- [ ] No builder's question became a requirement without the user seeing it; the others are in Open Questions with a default
- [ ] Summary shows files changed and remaining issues
- [ ] A brief-stage spec was routed to `/myspec:feature-spec` or got the light brief check only, and was not approved

## Integration

**Called by** [OPTIONAL]: `/myspec:feature-spec` with `--from-author` (the user chose the review up front)
**Suggests** [OPTIONAL]: `/myspec:cross-spec-validation` — validate against related specs, only when another spec exists (`_shared/cross-spec-offer.md`)
**Next** [REQUIRED]: `/myspec:feature-tech-spec` — create technical design once spec is approved; with an existing tech-spec.md, the stage `_shared/cross-spec-offer.md` names
