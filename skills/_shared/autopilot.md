# Autopilot

Opt-in mode for the feature pipeline skills whose `AskUserQuestion` gates otherwise block: `feature-spec-review`, `cross-spec-validation`, `feature-tech-spec-review`, `feature-plan`, `feature-implement`, `feature-complete`, `feature-update`, `feature-quick`. One feature run can hit a dozen gates before any code exists (issue #98), most of them confirming the option the skill already recommends. Autopilot answers those gates for the user and still stops where their judgment is the point.

## Turning it on

Autopilot is on only when the user asked for it in this session: the words "autopilot" or "proceed without asking", or `--autopilot` in the skill's arguments. Never infer it from silence, speed, or an earlier session. It stays on for the pipeline skills this run hands off to, until the user turns it off. It never skips a stage or does a stage's work outside its skill: a new feature still starts at `feature-spec`. Only a request that fits a shorter route in `.claude/rules/workflow.md` (bug fix, small change, or `feature-quick` for a medium change) runs without the pipeline, as it would without autopilot; "clear" or "quick" is not a condition. Announce it once: "Autopilot on — taking recommended options; stopping on Critical findings, failing probes, and outward-facing actions."

## At a gate

| Gate | Autopilot answer |
|------|------------------|
| Option list with one marked `(Recommended)` | That option |
| "Review passed. Approve …, and what next?" | The recommended "Approve, then …" option, when the skill's own rule says the review passed (no Critical/High open). During a `/myspec:playbook run`, "Approve and stop here" ([run.md](../playbook/references/run.md#a-skills-own-next-step)) |
| Next-step / hand-off choice | The recommended skill, invoked directly. During a `/myspec:playbook run`, the playbook picks the next node instead ([run.md](../playbook/references/run.md#a-skills-own-next-step)) |
| `feature-implement` milestone checkpoint (continue, stop or fresh) | `continue`, even when `fresh` is marked `(Recommended)`: autopilot runs the plan to its last milestone. A failed or blocked probe still stops (below) |
| `feature-implement` final review says NEEDS FIXES | "Fix the blockers", for two rounds: the fixes stay inside the approved spec. It never accepts a blocker |
| Fixes tagged `[requires confirmation]` with no Critical among them | Apply the ones the skill recommends; leave the rest unapplied and listed. A builder's question (`feature-spec-review` Step 7) goes into Open Questions with its default, never into a requirement |
| An optional pass that only works on the user's own answers (`feature-complete`'s comprehension offer) | Skip it — an answer autopilot gives teaches nobody |

Print each decision as it is made — `Autopilot: <gate header> → <option> — <why it was recommended>` — so the transcript shows what was chosen on the user's behalf. `feature-implement` also records it in the Execution Log as a `Ruling:` line, so it reaches "Rulings I made".

## Still stops and asks

Autopilot never answers these; ask exactly as without it:

- Any open **Critical** finding, in any review or gate, except one that the fix rounds of `feature-implement` still work on
- A checkpoint probe that came back FAIL or BLOCKED — fix and waive are the user's calls, and a waiver is never automatic
- An outward-facing or irreversible action: push, opening or merging a PR, deploy, publish, force operations, deleting data or files the user wrote. One exception: `--pr`, typed by the user on `/myspec:playbook run` or `/myspec:feature-complete`, approves pushing the feature branch and opening its PR, and nothing else
- `feature-implement`'s hard stops (Rulings, Not Stalls) and a dirty working tree at Step 0, except [a stopped run's own marks](../feature-implement/resume.md#leftover-marks)
- A gate with no recommended option (except the optional passes above, which are skipped), or one the skill says needs the user's decision by name (a `DEFERRED` requirement or an `ASK` failure in `feature-plan`, a scope cut)
- Spec Open Questions the user never answered, before `feature-plan` writes a plan (below)
- The user's own earlier answer contradicts the recommendation — their answer wins

At the end of the run, list every autopilot decision in the skill's summary so the user can reverse any of them.

## Open questions before planning

Under autopilot `feature-spec` writes each question it could not ask into spec.md's Open Questions with the default the spec uses, and the run goes on. A wrong default found after implementation costs a second pass through the whole pipeline; one question before planning costs nothing. So when Open Questions is not "None.", `feature-plan` gate 5 asks once with `AskUserQuestion`, quoting each line with its default. Options: "Defaults are right" and "Change some", neither `(Recommended)`, so autopilot never answers it. With no way to ask (non-interactive run), list the lines, write no plan, and stop.

- "Defaults are right": write each default into the requirement or AC it governs, remove its line (Open Questions becomes "None." when empty), set `last_updated`, then continue planning.
- A change: write no plan; run `/myspec:feature-update` with the change.
