# One-Phase Plans

Read from SKILL.md Step 4, before the phase review, when the whole plan has exactly one phase. There the phase review and the holistic review would read the same diff, so one review does the work of both. A second one, on `premium`, runs only when completion.md step 2 finds that the first no longer settles it: code changed, a finding was parked, or a probe was waived.

## Dispatch

Follow SKILL.md Step 4 (b) and [phase-reviewer-prompt.md](phase-reviewer-prompt.md), on the same `mid` tier, with two differences:

- **Package over `BASE_SHA`**, not `PHASE_BASE`: `"<plugin lib>/review-diff.sh" "$BASE_SHA" "$STATE/phase-N-review.diff"`.
- **The section below**, inserted between the prompt's `## Your Job` and `## Severity Calibration` sections:

```
    ## This Is Also the Final Review

    The plan has one phase, so no other reviewer reads this diff after you
    approve it. Check the whole feature as well:

    **Requirements and acceptance criteria:** is every requirement and every
    criterion in [spec.md path] met by the code, including the ones no task
    cites? A criterion is often one example of a requirement: judge the whole
    requirement. Each one counts as a named risk: when the diff has no code
    for it, search the repo before you judge it, because code from before
    this change can meet it. Deferred: [each `DEFERRED` row of the plan's Spec Coverage
    table, or "none"]

    **Callers and sibling paths:** for each function, type, response or
    config value the diff changes, find who else uses it or does the same
    job outside the diff. Each changed symbol counts as a named risk, so
    search the repo for it. A caller the diff breaks, or a sibling path that
    still breaks a requirement, is a finding.

    **Architecture:** does the code follow [tech-spec.md path]: its
    interfaces, its edge cases, where it says values come from? Report each
    deviation nobody justified.

    **Critical path:** is it tested end to end, across the tasks?

    **Deferred minors:** [every `Deferred minor` line logged so far, or "none"]

    A Minor finding of yours, or a deferred one, ships as recorded. Report
    one that must be fixed before merge as Important. A requirement or a
    criterion that is not fully met, and not deferred, is at least Important.

    Add these parts to the report, before the overall phase verdict:

    **Requirements and criteria coverage:** one line per ID: ✅ met | ⚠️
    partially met | ❌ missing, with what is missing | ➖ deferred. Every ID
    appears once; a met requirement may share the line of the criteria that
    cover all of it. Without an ID in spec.md, quote the first words of the text

    **Not proven** (above) covers every requirement and criterion too, not
    only the listed IDs: one no test exercises belongs there, even when met,
    unless it is deferred.

    **Integration issues** and **Architecture deviations:** each with
    file:line, or "none"

    **Deferred-minors triage:** one line per entry: SHIPS AS RECORDED | MUST
    FIX (then also an Important finding above), with the reason

    APPROVED then means: ready to merge.
```

Its findings are logged as `phase-review`, never a second time as `holistic`.

## After the verdict

- **APPROVED** — it is the feature's holistic review. Before the `done` stamp, write the report verbatim to `${aiDir}/features/{feature}/holistic-review.md` with the frontmatter from [holistic-reviewer-prompt.md](holistic-reviewer-prompt.md#persisting-the-report): `head_sha` is the HEAD it reviewed, `verdict` is `ready-to-merge`. Commit it with the checkbox flips. completion.md then decides whether it still stands.
- **ISSUES_FOUND** — triage and fix as SKILL.md Step 4 (c) and (d) say, and write no report. The code changes after this review, or a finding is parked, so completion.md runs the separate holistic review.
