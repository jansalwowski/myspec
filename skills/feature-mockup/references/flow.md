# Flow mode (`--flow`)

Builds the screens of a multi-step journey (wizard, multi-stage form, approval flow) from the feature's flow model, `${aiDir}/features/{feature}/flow.yml`: one screen per step, one shared data journey, and a control for every transition. Everything in SKILL.md applies, with the rules and step changes below. `<plugin lib>/flow-check.mjs` checks the flow before the build and the screens after it; `<plugin lib>` is the path SKILL.md resolves.

## Rules

| Concern | Rule |
|---|---|
| **The flow is the source** | Never add a step, transition or field in a mockup, not even to make a screen work. A missing one is a gap in the spec: route it as in Phase 1 step 1, do not draw it. |
| **One file per step** | `${aiDir}/features/{feature}/mockups/{step-id}{extension}`, in the project's file-name case (`contact-details.html`, `ContactDetails.vue`). Every step gets one, `wait` and `end` steps included. A step with no `reqs` (often a `wait` or `end` step) traces to the AC of a transition that leads to it. Never drop a step as scope creep: one that no AC covers is a spec gap for the handoff list. |
| **A control per transition** | Every transition the user fires from a step is a control with `data-flow="{event}"`. One that changes the screen is a link with a literal `href="#{to}"` in its tag, not a bound `:href` or a click handler (the Navigation guard): one link per target, so a review has a `change` link to each collecting step. Guarded transitions on one event share one control, linked to the `guard: else` target. Not controls: `-failed` events (a `state=error` preview control shows them), `timeout`, and the forward events of a `wait` step (another actor fires them). |
| **One data journey** | Every value a screen shows for a flow field is copied from `mockups/flow-fixture.json`, exactly as written there. A step shows the values of the fields it `uses`, and the default state of a step that `collects` a field shows it filled in. Sample data that is not a flow field follows the *Inline mock data* guard as usual. |
| **No variants** | A step whose layout is contested is built as one screen here; run `/myspec:feature-mockup {feature}` for that surface afterwards. |

## Step changes

### Phase 1 step 1 — Resolve feature

After the spec check:

- No `flow.yml` → stop and offer `/myspec:feature-spec {feature} flow`, which writes it.
- A brief-stage spec → refuse: a flow model needs the full spec. Offer `/myspec:feature-spec {feature}`.
- The flow has fewer than 3 steps before an end step and no guarded transition → say so and offer the default mode; go on only if the user asks.

Then check the flow. Run the checker as a command of its own, with nothing chained before or after it: no `cd`, `cat`, `;` or `echo $?`. Permission rules match the command as typed. Its last line states the result, so you do not need the exit status.

```bash
node "<plugin lib>/flow-check.mjs" "${aiDir}/features/{feature}/flow.yml"
```

- Exit 0, `flow-check: no findings` → go on.
- Exit 3, `flow-check: N finding(s)` → show every finding with its path. Each one is a gap in the spec, so stop and route it: before tech design, `/myspec:feature-spec {feature} flow` rewrites `flow.yml` from the amended spec; after it, `/myspec:feature-update`. Go on only when the user names the findings to accept for now; list them in the handoff list.
- Exit 2, `flow-check: <file>: <message>` → the file does not parse or has the wrong shape: show the message and route it as for exit 3.

List the flow's `open-questions` to the user before the dossier.

### Phase 1 step 3 — Dossier

When the flow has a guarded transition and the spec does not say, add this question (it keeps the 4-question cap): "What happens to answers from a branch the user leaves?" Clear them and leave them off review (Recommended) / keep them and show them as not sent.

### Phase 1 step 4 — Inventory (replaced)

Propose one entry per step, in the order of the longest fixture path, then the rest. Each entry has:

- **File name** and step type.
- **Source AC**: the ACs that cover the step's `reqs`, or for a step with no `reqs`, per the Rules table.
- **Controls**: one line per event, with its target.
- **States**: default; `loading` when a transition into the step has `loads: true`; `error` for each `-failed` transition from the step; `waiting` for a `wait` step.
- **Production sibling** and **edge matrix**, as in the default inventory.

Confirm the inventory with one `AskUserQuestion`. Skip the variants follow-up.

### Before Phase 2 — Write the shared data journey

Write `${aiDir}/features/{feature}/mockups/flow-fixture.json`:

```json
{
  "_meta": { "feature": "{feature}", "created": "YYYY-MM-DD" },
  "values": { "age": "34", "email": "ana.silva@example.com" },
  "paths": [
    { "id": "approved", "persona": "Ana, 34, applies and is approved", "steps": ["eligibility", "contact", "review", "approval", "done"] },
    { "id": "too-young", "persona": "Tom, 16, cannot apply", "steps": ["eligibility", "not-eligible"] }
  ]
}
```

- `values`: one value per field in `flow.yml`, from `seed.json` and `scenarios.md` when they have one, realistic otherwise, in the text form the screens show (`"4 500 EUR"`, not `4500`).
- `paths`: one per journey in `scenarios.md`, then more until every forward transition a forward walk from `start` can reach is on a path. Each path starts at `start`, ends on an `end` step, and has a persona.

### Phase 2 step 1 — Write

In each step's file, also:

- Add the controls from the inventory, per the Rules table.
- Show the step's position on its first fixture path ("Step 2 of 4"). A stepper lists that path's steps, with no step from another branch. A step on no fixture path (reached only by an Out event, such as a `cancelled` end step) shows no position.
- On a `review` step, list every field it `uses` with a `change` control to the step that collects it.
- In the `error` state, keep the entered values, say what failed and what to do, and keep the control that retries.
- In the `waiting` state of a `wait` step, say who acts next and what the user can do meanwhile.

### After all files — Check the screens

```bash
node "<plugin lib>/flow-check.mjs" "${aiDir}/features/{feature}/flow.yml" --mockups "${aiDir}/features/{feature}/mockups"
```

Fix each R0, R5, R21 and R22 finding in the screens or the fixture, and run it again, as a command of its own, until it prints `flow-check: no findings`. A finding that needs a new step, transition or field is a spec gap: route it as in Phase 1 step 1. A finding you cannot fix in the screens or the fixture: show it, and go on only when the user accepts it; list it in the handoff list.

### Phase 3 and Wrap up

- After each change to a screen or the fixture, run the screen check again.
- Commit message: `mockup({feature}): {N}-step flow — {comma-list-of-step-ids}`. Stage `flow-fixture.json` with the screens.
- The handoff list also holds each accepted flow finding and each spec gap found while building, routed to `/myspec:feature-spec {feature} flow` or `/myspec:feature-update`.

## Verification Checklist

SKILL.md's checklist applies to every file, plus:

- [ ] `flow-check.mjs` on `flow.yml` exited 0 before the build, or the user accepted the named findings
- [ ] `flow-check.mjs --mockups` exited 0 at the end, or only accepted findings remain
- [ ] One mockup file per step, named by step id; no step, transition or field exists only in a mockup
- [ ] Every value shown for a flow field is the fixture's value, written the same way
- [ ] Every fixture path starts at `start`, ends on an `end` step and has a persona; together they take every forward transition a forward walk can reach
- [ ] Every review step lists the fields it uses, each with a `change` control
- [ ] Spec gaps found during the build are in the handoff list, not drawn in a mockup
