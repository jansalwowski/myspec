# Fixing Blockers

Read from completion.md, when the user picks "Fix the blockers", or when a run starts with findings of `holistic-review.md` or `conformance-report.md` to fix. Each blocker becomes a task in the plan, so progress, resume and the phase review work as for any task. `<plugin lib>` is the path SKILL.md resolves.

## 1. List the blockers

- From `holistic-review.md`: every entry of its NEEDS FIXES list, every ❌ or ⚠️ requirement or criterion, and every MUST FIX triage line. The same defect named twice is one blocker. Leave out a blocker with an `Accepted (final review)` line in the Execution Log: the user decided to keep it.
- From `conformance-report.md`: the findings the user routed here, by the ID in its findings table. A report without IDs is older: match by the finding's text, and ask the user when two rows fit.
- Read the code at HEAD for each one. A `[x]` task is no proof that it works, and the report is no proof that it is still broken. A blocker the code no longer has gets no task: say so.
- A blocker that only a changed requirement or design can settle is not a fix: take it to [scope-change.md](scope-change.md).

When no blocker is left, add no task. Append `Review fixes (round R): no task — {blocker}: not in the code at {HEAD sha}, {file:line and what it does}; …` to the Execution Log (R as in section 2, step 5) and commit it like the plan. Then follow completion.md from step 1 and run its full review, with this line in the evidence: the old report no longer describes the code.

## 2. Add the fix tasks

Append only. No existing task text, checkbox or Execution Log line changes. One line may be added to a finished task: when the fix alters or drops what it built, put `**Reworked by:** Task {M}: {what changes}` under its heading, so that later reviews judge it through the fix task.

1. **Tasks.** One per blocker; blockers with one cause, or in the same function, share a task. Take the next free task numbers and follow [plan-templates.md](../feature-plan/references/plan-templates.md): the Spec contract quotes the criterion that is not met, and Step 1 is a test that fails on the current code for the reason the blocker gives. Under the heading, add one line per blocker:

   `**Fixes:** {REQ-/AC- ID, "integration" or "architecture"} — {missing | partial | contradicts the spec | broken integration | deviation | not tested}: {the blocker in one line} ({report file})`
2. **Phase.** All fix tasks go in one new phase with the next free phase number: a row at the end of the last milestone's Execution Order table, Mode `sequential`, `Depends On` the phase before it.
3. **Probes.** When a fix changes what a checkpoint probe exercises, add that probe to the last milestone's block under a new ID, with the value it must show now and `(replaces P1)` at its end. The old pass was for the old code. [probe-gate.md](probe-gate.md#after-a-fix-phase) says which probes run.
4. **Spec Coverage.** Add the fix task to the Tasks cell, and its test to the Test cell when the table has one, of each requirement it fixes. Set the plan's `last_updated`.
5. **Log and commit.** Append `Review fixes (round R): {blocker} → Task N; …`, where R is 1 plus the number of such lines already in the log. Commit the plan as `docs({feature}): add review fixes, round R`, unless HEAD is the default branch.

## 3. Run the phase

Set the orchestration marker again (`"<plugin lib>/session-event.sh" implement start`, run alone), because completion.md removed it. Then run the new phase from SKILL.md Step 3 like any other: implementers, barrier, phase review, fix loop, checkboxes. A probe added in section 2 runs at Step 5 (b). Then go to Step 6: completion.md step 1 checks the suite again before the review.

## 4. Review again, on the affected scope

This replaces the full holistic review in completion.md step 2 when `holistic-review.md` exists and only the fix phase changed code after it: `git diff --stat <its head_sha> <Base (Phase N) of the fix phase> -- . ':(exclude)${aiDir}'` and `git diff --stat <its head_sha> HEAD -- <spec.md> <tech-spec.md>` both exit 0 with no output. With other output, a non-zero exit or no such report, run the full review.

1. `"<plugin lib>/review-diff.sh" <head_sha of the report> "$STATE/feature-rereview-R.diff"`.
2. Dispatch [holistic-reviewer-prompt.md](holistic-reviewer-prompt.md) fresh, on `premium`, with that package, and insert this before its `## Your Job` section:

```
    ## This Is a Re-Review

    An earlier review of this feature found blockers, and a fix phase
    followed. The package holds only what changed since that review.

    **Earlier report:** [holistic-review.md path]
    **Blockers:** [each blocker from section 1, with its fix task]

    1. Verdict each blocker first: ADDRESSED | NOT ADDRESSED, with file:line
       and the check you ran. The defect itself must be gone. A weakened
       test does not address it.
    2. Judge again every requirement, criterion, integration issue and
       triage entry that the changed code can affect. Look for what the fixes broke.
    3. Copy every other line from the earlier report and mark it
       "(unchanged)". Do not review again code that the fixes did not
       touch.

    Write the whole report, with every requirement and acceptance criterion in it.
    When the earlier report has no line for one, judge it now.
```

3. Save the report over `holistic-review.md`, log its new findings and commit it, as completion.md step 2 says. Then go on at completion.md step 3.

## Two rounds

After round 2 a blocker that is still open is no longer a routine fix. completion.md asks again, without a recommended option, and the user decides.
