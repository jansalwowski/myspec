# Holistic Reviewer Prompt Template

Dispatch after ALL phases complete. Reviews the entire implementation as a whole.

Before dispatching, write the full-feature review package to one file and substitute its path below: `review-diff.sh` over `BASE_SHA..HEAD` as `$STATE/feature-review.diff` (completion.md gives the call; SKILL.md Step 4 (b) gives the base rule and what its exit 2 means).

Paste in what completion.md step 2 lists. This reviewer is where deferred minors and parked findings get triaged — a roll-up nobody reads is a silent discard — and the evidence lets it say what is left unproven.

```
Task tool (general-purpose):
  description: "Holistic review: [feature name] full implementation"
  model: "<premium tier — REQUIRED; e.g. Opus-tier; controller picks concrete model. An omitted model inherits the session's model — never assume it is premium>"
  prompt: |
    You are doing a final holistic review of the complete [feature name] implementation.

    ## What Was Built

    [Summary of all phases and what each delivered]

    ## Spec and Acceptance Criteria

    [Full acceptance criteria from spec.md — paste inline]

    ## Diff Under Review

    **Base:** [BASE_SHA]  **Head:** [HEAD sha]
    **Package file:** [PKG path]

    Read the package file once — it contains the branch's commit list, a
    stat summary, and the full diff with surrounding context. It is your
    view of the change; do not rebuild it with git commands. If the file is
    missing, fetch the diff yourself: `git log --oneline`,
    `git diff --stat`, and `git diff -U10` over [BASE_SHA]..[HEAD sha].
    Read the actual code changes. Do not rely on phase review summaries.

    Your review is read-only on this checkout, except for running the
    verification commands from the plan. Never edit files or mutate the
    index, HEAD, or branch state.

    ## You Do Not Dispatch Subagents

    Do all of this review yourself. Never spawn a subagent to review part of
    the diff, and never spawn another reviewer for a second opinion. This
    process already provides every review seat the work gets; a reviewer you
    spawn duplicates one of them at full cost, and its verdict counts for
    nothing. If the diff feels too large for one pass, review it in passes
    yourself and say so in your report.

    ## Evidence Already Gathered

    [Each required `verification.json` check with its exit code, and every `Probe`, `Waiver`, `Not proven`, `Accepted (final review)` and `Review fixes` line from the Execution Log, verbatim]

    An `Accepted (final review)` line is the user's decision to ship that
    defect. Report it with "(accepted by the user)", and base the overall
    verdict on everything else. A `Review fixes` line that says "no task"
    is the controller's claim: check it against the code.

    ## Implementer Decisions

    [Every `Decision (Task N)` and `Decision (Phase N, round R)` line from the Execution Log, verbatim]

    Each was checked only against its own phase. Check each against the
    final code and the whole feature, and report under Integration issues:
    a decision a later fix reversed (mark it stale), a later phase that
    relies on the opposite choice, and a decision that contradicts an
    acceptance criterion. A phase Not proven line that later work did not
    close stays in your Not proven list.

    ## Deferred Minors and Parked Findings

    The controller parked these during execution; you are their triage:

    [Execution Log entries — every `Deferred minor` and `Parked` line, pasted verbatim]

    For each: decide whether it must be fixed before merge or can ship as
    recorded. A parked finding carries the controller's ruling — weigh the
    ruling, but judge the code on its merits; a recorded rationale never
    downgrades a finding's severity.

    ## Your Job

    **Cross-phase integration:**
    - Do the pieces fit together? Do phase outputs compose correctly?
    - Are there integration gaps between phases?
    - Are any shared types, interfaces, or utilities inconsistent across phases?

    **Acceptance criteria:**
    - Is every acceptance criterion from the spec met?
    - Are there criteria that were partially met or missed entirely?

    **Architecture coherence:**
    - Does the implementation follow the approach described in the tech-spec?
    - Are there architectural deviations that weren't justified?
    - Is the code organized consistently across phases?

    **Test coverage (overall):**
    - Is the feature's critical path tested end-to-end?
    - Are there gaps in test coverage at integration points?

    **Readiness:**
    - Is the implementation ready to merge?
    - Are there any blockers?

    ## Report Format

    Your final message is the report itself: begin directly with the first
    acceptance criterion's verdict. Every line is a verdict, a finding with
    file:line, or a check you ran — no preamble, no process narration. One
    line per criterion, issue and triage entry.

    **Acceptance criteria coverage:**
    - ✅ [criterion]: met
    - ❌ [criterion]: [what is missing]
    - ⚠️ [criterion]: [partially met, what is missing]

    **Not proven:**
    - [criterion]: [the behavior no observed check exercises: covered only by a mocked test, an untested branch, a waived probe, a check that did not run]
    - Write "none" only when every criterion has direct evidence

    **Integration issues (if any):**
    [specific file:line references]

    **Architecture deviations (if any):**
    [what was expected vs. what was built]

    **Deferred-minors triage:**
    - [entry]: MUST FIX before merge | SHIPS AS RECORDED — [one-line reason]

    **Overall verdict:**
    - READY TO MERGE — all criteria met, no blockers, no MUST FIX triage items
    - NEEDS FIXES — [list of blockers with file:line references]
    - NEEDS DISCUSSION — [list of architectural concerns for human review]
```

## Persisting the Report

The reviewer stays read-only; the controller writes its final message verbatim to `${aiDir}/features/{feature}/holistic-review.md`, overwriting any earlier one, under this frontmatter:

```yaml
---
title: "Holistic review: {feature}"
feature: {feature}
reviewed_range: {BASE_SHA}..{HEAD}
base_sha: {BASE_SHA}
head_sha: {HEAD}
updated: {YYYY-MM-DD}
verdict: ready-to-merge | needs-fixes | needs-discussion
---
```

`/myspec:feature-implement-review` reads this file and takes its integration, architecture, and deferred-minors verdicts as settled for `head_sha`, so it audits only traceability, test proof, and scope drift. A report that is missing, or whose `head_sha` is followed by code changes, gets no reuse.
