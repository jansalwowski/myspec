# Completion

Read from SKILL.md Step 6, once every milestone is complete. `<plugin lib>` is the path SKILL.md resolves.

**Findings to fix.** When the user, or `/myspec:feature-implement-review`, starts this run to fix findings of a saved review, read [fix-blockers.md](fix-blockers.md) now, before step 1. Skip this once the run has logged its `Review fixes` line for them.

1. Remove the orchestration marker (`"<plugin lib>/session-event.sh" implement stop`) so the Stop hook blocks again, then run `"<plugin lib>/verify-suite.sh" --log "$STATE/final-verify.log"` (a Bash `timeout` above its run time, at most 600000 ms, or in the background past 9 minutes, waited for inside the turn, since a Stop beside a live suite blocks), which runs every required `.claude/verification.json` check, reuses a pass from the same tree (the last barrier's, when no fix followed it), and lets the Stop hook reuse this run.
2. The final review. A saved `holistic-review.md` counts in the first three cases only when its coverage list has every requirement and acceptance criterion of spec.md. A report from an older version can hold the criteria only: then run the full review.

   **One-phase plan already reviewed:** the phase review was also the holistic review ([one-phase.md](one-phase.md)) when all of these hold:
   - the whole plan has exactly one phase
   - `holistic-review.md` has `verdict: ready-to-merge`, and `git diff --stat <its head_sha> HEAD -- . ':(exclude)${aiDir}'` exits 0 with no output (a non-zero exit means the report is stale)
   - the Execution Log holds no `Parked` and no `Waiver` line, and no check in step 1 failed

   Then dispatch nothing, use that report as the holistic verdict, and go to 3. A probe that passed after the review settles the Not proven line it exercised: print that line with the probe's ID.

   **Blockers already known:** when `holistic-review.md` has `verdict: needs-fixes` or `needs-discussion`, and both the `git diff` above and `git diff --stat <its head_sha> HEAD -- <spec.md> <tech-spec.md>` exit 0 with no output, nothing it judged has changed. Dispatch nothing and go to 3. This does not hold when fix-blockers.md found no blocker left in the code and sent you here: run the full review.

   **After a fix phase:** the review runs on the affected scope only, as [fix-blockers.md](fix-blockers.md) section 4 says.

   Otherwise build the full-feature review package: `"<plugin lib>/review-diff.sh" "$BASE_SHA" "$STATE/feature-review.diff"` and dispatch the holistic reviewer (`./holistic-reviewer-prompt.md`) on the `premium` tier with the package path, every requirement and acceptance criterion of spec.md, the plan's `DEFERRED` rows, the exit code of each required `verification.json` check, and the plan's Execution Log entries (deferred minors and parked findings to triage, probes, waivers, phase Not proven lines, and `Accepted (final review)` and `Review fixes` lines to weigh as evidence, decisions to check across the feature). Apart from these cases this pass is mandatory — never skipped, never downgraded to a cheaper tier: it is the only pass that sees the whole feature in its final state. Write its report to `${aiDir}/features/{feature}/holistic-review.md` (frontmatter in the prompt file) and commit it with the commit trailers (SKILL.md Step 3): `/myspec:feature-implement-review` reads it and skips what it already covers. Log its findings in one call: `"<plugin lib>/implement-state.sh" finding {feature} final holistic:<severity>...` (no finding, no call), with a NEEDS FIXES blocker as `critical`, any other ❌ or ⚠️ requirement or criterion, integration issue or architecture deviation as `important`. Never log again a finding an earlier stage raised, such as a deferred minor or parked finding it triages.
3. Print the completion report. Evidence comes first, so a red or missing check is not buried under the summary. In order: **Evidence** — each required `verification.json` check with its exit code, then every `Probe` line (verdict, observed value, artifact path), then each paid check held for the user ([paid-checks.md](paid-checks.md)) with its command, marked not run; the holistic verdict with its coverage lines (✅, ⚠️, ❌ or ➖, for every requirement and acceptance criterion), its blockers and its **Not proven** list; the milestone summary, with any live demo URL; **"Rulings I made"** — every `Ruling:` line from the Execution Log, in the order made, each with its cost-if-wrong; **"Decisions implementers made"** — every `Decision` line, in log order, with any the holistic review called stale marked so; every `Scope change`, `Waiver:`, `Review fixes` and `Accepted (final review)` line; and the deferred-minors triage outcome. Write "none" for an empty list. The rulings list is exhaustive: if the Execution Log holds a ruling, the report holds it. This report is the only place the decisions taken on the user's behalf reach them.
4. **Ask the user what to do next** via `AskUserQuestion` — do not auto-hand-off. Once they answer, stop any demo the final milestone left running ([probe-gate.md](probe-gate.md#demo-teardown)).

   **NEEDS FIXES** — question "The final review found {n} blockers. What next?", header "Blockers":

   | Option | Does |
   |--------|------|
   | Fix the blockers (Recommended) | [fix-blockers.md](fix-blockers.md). After two rounds of `Review fixes` in the Execution Log, no option is recommended |
   | Accept them | Ask for the reason. Log `Accepted (final review): <blocker> — <the user's reason>` per blocker, commit, then ask the READY TO MERGE question. A blocker with such a line is not counted or asked about again |
   | Stop here | Leave the branch as it is. `/myspec:feature-implement` comes back to this question |

   **NEEDS DISCUSSION** — show each concern with what the spec or tech-spec says and what the code does, header "Concerns", no option recommended: "Change the code" ([fix-blockers.md](fix-blockers.md)), "Change the spec or design" ([scope-change.md](scope-change.md), from its step 4), "Accept them" and "Stop here" as above.

   **READY TO MERGE:**

```
question: "Implementation complete. What next?"
header:   "Next step"
options:
  - "feature-implement-review" → REQ/AC traceability, test trace, scope drift on top of
                                  holistic-review.md; persists conformance-report.md
  - "/code-review"              → Claude Code's built-in bug review of the branch diff
  - "feature-complete"          → skip the reviews; sync docs, archive plan, merge
  - "Stop here"                 → leave the branch as-is; continue later
```

Recommend `feature-implement-review` when the user accepted a blocker, any requirement or criterion came back ⚠/❌, its Not proven list names one with no test at all or a waived probe (mocked-only coverage alone does not count), a probe was waived, or the plan has 10+ tasks; otherwise `feature-complete`, since the holistic pass already checked every requirement and criterion. Execute the choice: invoke `/myspec:feature-implement-review`, the built-in `/code-review` (not a myspec skill; Claude Code only), `/myspec:feature-complete`, or stop and report the branch name. The two review passes are complementary, not exclusive (conformance vs. bugs) — after one finishes, log its new findings with the same call, stage `implement-review` or `code-review` (High as `important`, Medium and Low as `minor`, a `/code-review` finding as `important`), then offer this choice again so the user can run the other or proceed.
