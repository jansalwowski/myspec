# Flow Model (`flow.yml`)

A machine-checkable model of a multi-step workflow: the steps, the transitions between them, and the fields each step collects and uses. Mockups, the tech-spec and the code read it, so every stage shares one flow instead of inferring its own. Needs `spec.md` past the brief stage; Step 6 offers it once the spec is approved. Not for screen layout or visual design.

## When it applies

Offer it only for a bigger workflow. The spec describes at least one of:

- one user journey of 3 or more steps (a multi-stage form, a wizard, onboarding, checkout);
- a branch: an answer or a condition that changes which steps follow;
- a hand-off between actors (submit, then approve or reject).

A single form, a settings page or a list with a detail view gets no offer. On the `flow` route the user asked for it: when the spec matches none of the above, say so in one line, then write it.

## Procedure

1. Read `${aiDir}/features/{feature}/spec.md`: user stories, acceptance criteria, business rules. Read `scenarios.md` when it exists: each journey there must become a path through the flow.
2. List the fields (question protocol). For each piece of data the journey collects, write why it is needed. A field with no reason is a gap, not a field.
3. List the steps from the user's point of view. Start with one question or decision per step, and put eligibility first. Give each step a type and its `collects` and `uses`. `collects` is unconditional: a field asked only in some cases gets its own step behind a guarded transition.
4. Write the transitions. For each step, cover forward, and Back or a way out; for a review step, a `change` transition to each step it summarises, with `returns:` set to the review step; for each branch, every case plus an `else`; for each transition that loads or submits data, its `-failed` transition.
5. Walk the checklist below. Do not invent behaviour the spec does not state, not even to pass the checklist: a missing way out, failure or step is a gap, not a new transition. Each gap goes in `open-questions` and is named to the user. A gap that changes a requirement goes back to `spec.md` (the user amends it, then reruns `/myspec:feature-spec-review`). This step never edits spec.md.
6. Write `${aiDir}/features/{feature}/flow.yml` in the format below.

## Format

```yaml
_meta:
  feature: "{feature-name}"
  version: 1
  created: "YYYY-MM-DD"
start: eligibility
fields:
  - { id: age, why: "Decide eligibility" }
  - { id: email, why: "Send the confirmation and the decision" }
steps:
  - { id: eligibility, type: step, title: "Check you can apply", collects: [age], reqs: [REQ-001] }
  - { id: contact, type: step, title: "Your contact details", collects: [email], uses: [age], reqs: [REQ-002] }
  - { id: review, type: review, title: "Check your answers", uses: [age, email], reqs: [REQ-003] }
  - { id: approval, type: wait, actor: approver, title: "Waiting for approval" }
  - { id: done, type: end, outcome: success, title: "Application approved" }
  - { id: not-eligible, type: end, outcome: stopped, title: "You cannot apply" }
  - { id: cancelled, type: end, outcome: stopped, title: "Application cancelled" }
transitions:
  - { from: eligibility, event: continue, guard: "age under 18", to: not-eligible }
  - { from: eligibility, event: continue, guard: else, to: contact }
  - { from: eligibility, event: cancel, to: cancelled }
  - { from: contact, event: back, to: eligibility }
  - { from: contact, event: continue, to: review }
  - { from: review, event: back, to: contact }
  - { from: review, event: change, to: eligibility, returns: review }
  - { from: review, event: change, to: contact, returns: review }
  - { from: review, event: submit, to: approval, once: true, submits: [age, email] }
  - { from: review, event: submit-failed, to: review }
  - { from: approval, event: approved, to: done }
  - { from: approval, event: withdraw, to: cancelled }
open-questions:
  - "Is a draft kept when the user cancels?"
```

| Key | Required | Meaning |
|---|---|---|
| `_meta` | yes | `feature`, `version`, `created` |
| `start` | yes | Id of the first step |
| `fields[]` | yes | `id`, and `why`: the reason the journey needs it |
| `steps[].id`, `type`, `title` | yes | `type` is `step` (the user reads, answers or decides), `review` (summary before a final action), `wait` (waiting for another actor or a slow process) or `end` |
| `steps[].collects` | no | Fields the step asks for, on every visit |
| `steps[].uses` | no | Fields the step shows, prefills or reads in a guard; a review step lists every field it shows |
| `steps[].reqs` | no | Spec requirement IDs the step serves |
| `steps[].actor` | no | Who acts on the step, only when the flow has more than one actor |
| `steps[].outcome` | on `end` | `success` or `stopped` (ineligible, cancelled, rejected, saved for later) |
| `transitions[].from`, `event`, `to` | yes | `to` is a step id |
| `transitions[].guard` | no | A plain-language condition. Guarded transitions with the same `from` and `event` end with `guard: else` |
| `transitions[].returns` | for a `change` from review | Where Continue goes after this transition: the review step |
| `transitions[].once` | no | `true` for a one-time action (submit, pay): Back or reload after it never repeats it |
| `transitions[].submits` | no | The fields sent when this transition fires |
| `transitions[].loads` | no | `true` when the transition fetches data before its target shows |
| `open-questions` | no | Gaps the spec leaves open |

Events fall in 4 kinds. A domain event (`approved`, `rejected`) counts as forward.

| Kind | Events |
|---|---|
| Forward | `continue`, `submit`, `resume`, domain events |
| Back | `back`, `change` |
| Out | `cancel`, `save-exit`, `withdraw`, `timeout` |
| Failure | `{event}-failed`, from the same step as `{event}` |

A path is a walk from `start` to an `end` step along forward events. The data rules run on every path; Back, change and failure edges are checked by the structure rules. Steps and fields describe the journey, not the code: no screen layout, component, route, endpoint or table names.

## Checklist

- [ ] Every step is reachable from `start`, and an `end` step is reachable from every step
- [ ] Every non-`end` step has a forward transition, except a `wait` step whose forward events come from another actor; an `end` step has no transitions out
- [ ] Every `step` and `review` has a Back or Out event; `start` needs only an Out event, and a step after a `once: true` transition needs no Back
- [ ] Every guarded `from` and `event` pair ends with `guard: else`
- [ ] Every loop (fix and retry, resubmit after rejection) has a transition that leaves it
- [ ] On every path, each field in `uses` or `submits` is collected on an earlier step of that path
- [ ] No field is collected on two steps of one path
- [ ] Every collected field is in `fields` with a `why`, and is used by a later step or submitted; every field in `fields` is collected
- [ ] A review step uses every submitted field and has a `change` transition to each step that collects one of them, each with `returns:` set to the review step
- [ ] Every transition with `submits` or `loads: true` has its `-failed` transition
- [ ] Every requirement about the journey is in some step's `reqs`, and every `scenarios.md` journey is a path
- [ ] Each gap is in `open-questions` and was named to the user
