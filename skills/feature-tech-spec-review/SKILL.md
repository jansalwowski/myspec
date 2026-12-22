---
name: feature-tech-spec-review
description: "Use when a tech-spec.md needs review for implementability, spec alignment and pattern conformance before planning. Do NOT use for spec.md (feature-spec-review) or code (/code-review)."
tags: [feature, tech-spec, validation, critical-thinking, review]
---

# Feature Tech-Spec Review

**Autopilot:** when the user opted in, answer this skill's gates per [`_shared/autopilot.md`](../_shared/autopilot.md).

## Arguments

- `/myspec:feature-tech-spec-review {feature}`: the workflow below.
- `--from-author`: `feature-tech-spec` runs this review right after writing the tech-spec. Step 9 returns the chosen next stage to `feature-tech-spec` instead of starting it.

## Independent Reviewer

Steps 1–6 are in [reviewer.md](reviewer.md) and run in a fresh subagent, so the review never reads the tech-spec with the context of whoever wrote it. Dispatch it per [`_shared/spec-reviewer-prompt.md`](../_shared/spec-reviewer-prompt.md), with `[REVIEWER_PATH]` set to `${CLAUDE_PLUGIN_ROOT}/skills/feature-tech-spec-review/reviewer.md`. It tags each fix per [`_shared/review-output.md`](../_shared/review-output.md#tagging-and-application-rules). Show the Requirement Coverage table, findings table and fix proposals it returns as they came back, with the reviewer's wording. Paste the coverage table verbatim, every row, never condensed into a sentence: the user checks each requirement's steps against it, then continue at Step 7. When the Agent tool is not available or the dispatch fails, read that file, run Steps 1–6 yourself and say so in one line.

## Workflow

Steps 1–6 (load context, structure and gates, review dimensions, spec alignment, pattern conformance, findings and fix proposals) run in the reviewer, per [reviewer.md](reviewer.md). The gates there that refuse approval are High or Critical findings, so Step 9 sees them.

7. **Classify and Apply Fixes**
   - Tag each proposal `[auto-fix]` or `[requires confirmation]` per [review-output.md](../_shared/review-output.md#tagging-and-application-rules). Apply `[auto-fix]` immediately. For `[requires confirmation]` (for example a split into sub-features, a removed or reordered step, a changed interface), propose and WAIT. With none of those, ask nothing here.
   - A finding about a rejected alternative that users would notice has two answers. Keep it out: add the marker, "left out by autopilot" when autopilot answers. Add it to the spec: the tech-spec stays `draft`. Finish Step 8, skip Step 9's questions, and start `/myspec:feature-update {feature}` with the option (with `--from-author`, return this answer instead).
   - Use diff format: `- old text` / `+ new text`

8. **Execute Changes**
   - Apply `[auto-fix]` proposals and confirmed `[requires confirmation]` proposals
   - Update `last_updated` date in frontmatter
   - If `based_on_spec_version` was stale but spec is unchanged: update it
   - When an applied fix addressed a Critical or High finding, or an applied `[requires confirmation]` or settled `[auto-fix]` fix changed the tech-spec, with or without `--from-author`: dispatch the reviewer once more before Step 9, with `[PRIOR_FINDINGS]` filled, and take its findings through Steps 7–8. In this round, ask about settled fixes too, per review-output.md, and when no Critical or High finding is open, put the fixes question and Step 9's approval in one `AskUserQuestion` call. Adding "left out by the user" or "left out by autopilot" to an Alternatives entry is no such change. There is no third round: what it leaves open is listed in Step 9, and a fix for a Critical or High finding applied in that round is unverified, so Step 9 counts that finding as open.

9. **Approve & Summary**
   - Show changes made (file paths, sections affected), and list the settled fixes applied without a question, per review-output.md
   - List remaining issues (if any were rejected)
   - If no Critical/High remain, ask in the same `AskUserQuestion` call as the approval below about each alternative that Decisions rejects, that would change what users see or can do, and that neither spec.md nor the user has decided. Leave out the ones already answered as a fix, and ask nothing when there is none:
     ```
     question: "The design leaves out: {each option, in the user's words}. Keep them out?"
     header:   "Left out"
     options:
       - "Keep them out (Recommended)" → add "left out by the user" ("left out by autopilot" under autopilot) to each one's Alternatives entry, after its technical reason if it has one
       - "Add to the spec"             → the tech-spec stays `draft`; run `/myspec:feature-update {feature}` with the options the user names
     ```
     "Add to the spec" wins over an "Approve" answer.
   - If no Critical/High remain, ask for the approval and the next stage in one question:
     ```
     question: "Review passed. Approve tech-spec.md, and what next?"
     header:   "Approve"
     options:
       - "Approve, then /myspec:feature-plan (Recommended)" → implementation planning
       - "Approve and stop here"                            → the approved tech-spec waits for /myspec:feature-plan
       - "Keep as draft"                                    → no status change, end the run
     ```
     On an "Approve" answer, set `status: approved` in tech-spec.md frontmatter, the transition `feature-plan` gates on (see the Status State Machine in `.claude/rules/feature-docs.md`). Then invoke the named skill, with one line that says so and no second question. With `--from-author`, return the answers to `feature-tech-spec`, which starts the stage.
   - With Critical/High remaining, the tech-spec stays `draft`: recommend addressing them and a re-review, never `/myspec:feature-plan`.

## Verification Checklist

After running the skill:

- [ ] Steps 1–6 ran in a reviewer subagent given only the paths, or the fallback was announced
- [ ] The returned findings cover reviewer.md's checks and gates, with severity, file and line, and include the Requirement Coverage table
- [ ] `[auto-fix]` fixes (per `_shared/review-output.md`) applied without asking
- [ ] Settled fixes were listed, each with the line that settles it, before the approval question
- [ ] `[requires confirmation]` fixes proposed and awaited
- [ ] The user was asked about each rejected alternative that users would notice and spec.md does not decide, as a fix or with the approval
- [ ] `last_updated` set to today after changes
- [ ] A fix that addressed a Critical or High finding, or a confirmed or settled fix that changed the tech-spec, got one re-review round before the approval question; one applied in that round left its finding open
- [ ] Summary shows files changed and remaining issues

## Integration

**Called by** [OPTIONAL]: `/myspec:feature-tech-spec` with `--from-author` (the user chose the review up front)
**Next** [REQUIRED]: `/myspec:feature-plan` — create execution-ready implementation plan once tech-spec passes review
