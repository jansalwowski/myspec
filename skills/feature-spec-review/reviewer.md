# Feature Spec Review: Reviewer Steps

Steps 1–6 of `feature-spec-review`. The reviewer subagent runs them. The main session runs them only when it cannot dispatch the reviewer. Steps 7–9 are in `SKILL.md`.

## Steps

1. **Load Context**
   - Read `${aiDir}/features/{feature}/spec.md`
   - Read `${aiDir}/features/{feature}/dependencies.md`
   - Read `${aiDir}/features/index.yaml` to verify feature status and dependencies
   - Read related feature specs listed in dependencies.md

2. **List the Builder's Questions**, before any checklist: a checklist narrows what you look for. Skip this step when spec.md's frontmatter has `stage: brief`. Read spec.md as the person who has to plan and build this feature and cannot ask the author anything. Go through it once per row, and write down every question that the spec does not answer and that two good builders would answer differently in a way a user notices:

   | Look at | Ask |
   |---------|-----|
   | Each action and each value shown | Which roles may do or see it? How does the app know who the person is? |
   | Each amount, count, date and state word | What exactly does it include, and from when to when? |
   | Each thing the feature creates | What happens to it later: changed, repeated, cancelled, expired, or its owner gone? |
   | Each pair of rules, and each existing feature it meets | Which one wins when both apply at the same time? |

   Ask only about changed lines, and what they touch, in two cases:
   - On a re-review: the lines that the applied fixes changed. The first round asked about the rest, and a new list each round would never end.
   - When index.yaml has the feature as `in-progress` or `complete`: the lines that the update changed (the newest row of the feature's CHANGELOG.md names them). The code already decided the rest.

   Leave out what the spec answers (a default in Open Questions counts as an answer), technical choices, and wording. Each question is one finding in Step 5: Issue starting with `Question:`, dimension **Completeness**, severity High when a wrong guess changes money, access, data or the main flow, else Medium. Its fix block names the possible answers, the recommended one first, instead of a diff, and is always `[requires confirmation]`.

3. **Analyze Structure**
   - Check spec.md and dependencies.md against [`_shared/spec-template.md`](../_shared/spec-template.md): frontmatter fields, every required section, `REQ-001` requirement IDs, `- [ ] AC-1:` acceptance criteria, the dependencies.md headings
   - Check for empty or stub sections
   - If spec.md's frontmatter has `stage: brief`, run the [Brief-Stage Check](#brief-stage-check) instead of the rest of this step and Step 4, then continue at Step 5

4. **Apply Review Dimensions**: check spec.md against each of the 8 [Review Dimensions](#review-dimensions) and run the [Detection Patterns](#detection-patterns). Then apply every [Cross-File Validation Rule](#cross-file-validation-rules).

5. **Present Findings**: one table per the [Output Format](#output-format), grouped Critical → High → Medium → Low, with line numbers. Put Low findings of the same dimension in one row, and requirements without an acceptance criterion in one row, but only findings that get the same tag in Step 6. Never merge or drop a question from Step 2 to keep the table short. Rate each finding by the [Severity Classification](#severity-classification).

6. **Propose Fixes**: for each finding, a concrete rewrite or addition in diff format (`- old text` / `+ new text`) with its rationale, tagged per [review-output.md](../_shared/review-output.md#tagging-and-application-rules). Never make up a reason or an owner for an "Out of Scope" entry: propose one only when spec.md, dependencies.md or index.yaml states it. Otherwise the fix is `Needs the reason from the user`, `[requires confirmation]` with no recommendation, and nothing is written until the user gives the reason.

## Brief-Stage Check

A brief-stage spec.md follows the brief shape in [`_shared/spec-template.md`](../_shared/spec-template.md#brief-stage), not the full one. Missing User Stories, Acceptance Criteria or dependencies.md are not findings. Check only:

| Check | Finding when |
|-------|--------------|
| Solution-free problem | The Problem line names a screen, button, tool or technology instead of the pain |
| Vague words | fast, simple, user-friendly, robust, intuitive, several, etc., and/or, should, with no number or example |
| Tags | An Open Questions line has no status tag (open, assumption, decision, fact) or no source tag (user, ticket, inferred) |
| Open lines | An `[open]` line has no resolve-by stage or no default |
| Shape | More than about 25 body lines, prose paragraphs, or fewer than 3 or more than 7 requirements |

Rate every finding Medium or Low: a brief blocks nothing. Add a line before the VERDICT line: `BRIEF: complete with /myspec:feature-spec`.

## Review Dimensions

| Dimension | Detection Patterns | What to Check |
|-----------|-------------------|---------------|
| **Completeness** | `TBD`, `TODO`, `???`, `etc.`, empty sections | Missing user stories, gaps in requirements, undefined edge cases, incomplete enumerations |
| **Consistency** | Contradictory requirements, conflicting priorities | Same concept described differently, requirements that contradict each other, misaligned acceptance criteria |
| **Clarity** | `might`, `could`, `possibly`; `should` without `must` | Vague language, unmeasurable criteria, ambiguous terms, unclear priorities. RFC-style `may` marking an explicitly optional requirement is correct usage (feature-spec mandates it) — flag `may` only when it leaves a *required* behavior undecided |
| **Scope** | Empty "Out of Scope", an "Out of Scope" entry with no reason and no owning feature, "nice to have" in requirements | Scope creep indicators, features contradicting "Out of Scope", undefined boundaries. Check every "Out of Scope" entry; one Low row covers all entries that lack both a reason and an owner |
| **Testability** | Acceptance criteria not in the `- [ ] AC-1:` form, subjective criteria | Unmeasurable criteria, untestable requirements, no clear pass/fail conditions |
| **Dependencies** | Feature names mentioned in spec.md | Dependencies not in dependencies.md, circular dependencies, missing features in index.yaml |
| **Assumptions** | `assumes`, `expects`, `given that`, implicit prerequisites | Hidden assumptions, unstated preconditions, undocumented system state requirements |
| **YAGNI** | `future`, `extensible`, `scalable`, `flexible` | Over-engineering, features without clear user value, premature optimization, "just in case" requirements |

## Detection Patterns

Run these checks against spec.md content:

```typescript
// Vague language (Clarity) — `may` excluded: it is the mandated marker for
// optional requirements; flag it only when it hedges a required behavior
/\b(might|could|possibly|perhaps|probably)\b/gi

// Incomplete enumeration (Completeness)
/\b(etc\.|and so on|and more|among others)\b/gi

// Unclear priority (Clarity)
/\bshould\b/gi  // Flag if not paired with "must"

// Unresolved decisions (Completeness)
/\b(TBD|TODO|FIXME|\?\?\?)\b/gi

// Potential scope creep (Scope)
// Check: Is "Out of Scope" section empty or generic?
// Check: Does each entry give a reason or name the feature that owns it?
```

Technical content is `feature-spec-cleanup`'s job, not a dimension here. If spec.md holds a code block or SQL, add one Low row that recommends `/myspec:feature-spec-cleanup`, and no other finding for it.

## Severity Classification

| Severity | Definition | Must Fix Before |
|----------|------------|-----------------|
| **Critical** | Blocks progression - contradictions, missing core requirements, broken dependencies | tech-spec |
| **High** | Must fix before tech-spec - unclear acceptance criteria, dependency issues | tech-spec |
| **Medium** | Should fix - vague language, missing edge cases, testability concerns | implementation |
| **Low** | Nice to have - wording improvements, documentation polish | feature-complete |

## Cross-File Validation Rules

### spec.md → dependencies.md
Headings are the ones in [`_shared/spec-template.md`](../_shared/spec-template.md#dependenciesmd).

- Every feature name mentioned in spec.md Requirements/User Stories must appear in dependencies.md "Feature Dependencies"
- If spec.md says "Out of Scope: Feature X", Feature X should NOT be in dependencies.md

### dependencies.md → index.yaml
- Every feature under "Feature Dependencies" must exist in ${aiDir}/features/index.yaml and be in this feature's `depends-on` list
- Every feature under "Dependent Features" must exist in ${aiDir}/features/index.yaml

### dependencies.md Bidirectional Check
The back-link rule is in [`_shared/spec-template.md`](../_shared/spec-template.md#dependenciesmd).

- If Feature A lists Feature B under "Feature Dependencies", then Feature B should list Feature A under "Dependent Features"
- Circular dependencies are an error: A depends on B, B depends on A

### Feature Status Compatibility
- Draft features cannot depend on other draft features
- In-progress features should not depend on draft features (warning, not error)
- Complete features can depend on any status

## Output Format

**REQUIRED:** Follow [../\_shared/review-output.md](../_shared/review-output.md) for the findings table, fix-proposal shape, and tagging rules. Example row for this skill:

```markdown
| Critical | Consistency | Contradictory requirements | spec.md | 45-47, 89 | REQ-003 requires admin approval, but AC-7 allows auto-approval |
```
