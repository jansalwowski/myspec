# Flow Model (`flow.yml`)

A machine-checkable model of a multi-step workflow: the steps, the transitions between them, and the fields each step collects and uses. Mockups, the tech-spec and the code read it, so every stage shares one flow instead of inferring its own. Needs an approved `spec.md`. Not for screen layout or visual design.

## When it applies

Offer it only for a bigger workflow. The spec describes at least one of:

- one user journey of 3 or more steps (a multi-stage form, a wizard, onboarding, checkout);
- a branch: an answer or a condition that changes which steps follow;
- a hand-off between actors (submit, then approve or reject).

A single form, a settings page or a list with a detail view gets no offer.

## Procedure

1. Read `${aiDir}/features/{feature}/spec.md`: user stories, acceptance criteria, business rules. Read `scenarios.md` when it exists: each journey there must become a path through the flow.
2. List the fields (question protocol). For each piece of data the journey collects, write why it is needed. A field with no reason is a gap, not a field.
3. List the steps from the user's point of view. Start with one question or decision per step, and put eligibility first. Give each step a type and its `collects` and `uses`.
4. Write the transitions. For each step, cover forward, Back, and the way out (cancel, save and exit); for a review step, a `change` transition to each step it summarises; for each branch, every case plus an `else`; for each step that loads or submits data, its failure.
5. Walk the checklist below on every path. Do not invent behaviour the spec does not state: each gap goes in `open-questions` and is named to the user. A gap that changes a requirement goes back to `spec.md` (the user amends it, then reruns `/myspec:feature-spec-review`). This step never edits spec.md.
6. Write `${aiDir}/features/{feature}/flow.yml` in the format below.

## Format

```yaml
_meta:
  feature: "{feature-name}"
  version: 1
  created: "YYYY-MM-DD"
start: eligibility                    # id of the first step
fields:
  - id: email
    why: "Send the confirmation and status updates"
  - id: company-name
    why: "Shown on the invoice"
steps:
  - id: eligibility
    type: step                        # step | review | wait | end
    title: "Check you can apply"
    collects: [age]
    reqs: [REQ-001]                   # spec requirement IDs this step serves
  - id: contact
    type: step
    title: "Your contact details"
    collects: [email]
    uses: [age]                       # shown, prefilled, or read by a guard
  - id: review
    type: review
    title: "Check your answers"
    uses: [age, email]
  - id: approval
    type: wait                        # waiting on another actor or a slow process
    actor: approver                   # only when the flow has more than one actor
    title: "Waiting for approval"
  - id: done
    type: end
    outcome: success                  # success | stopped
    title: "Application sent"
  - id: not-eligible
    type: end
    outcome: stopped
    title: "You cannot apply"
transitions:
  - { from: eligibility, event: continue, guard: "age under 18", to: not-eligible }
  - { from: eligibility, event: continue, guard: else, to: contact }
  - { from: contact, event: back, to: eligibility }
  - { from: contact, event: continue, to: review }
  - { from: review, event: change, to: contact, returns: review }
  - { from: review, event: submit, to: approval, once: true, submits: [age, email] }
  - { from: review, event: submit-failed, to: review }
  - { from: approval, event: approved, to: done }
open-questions:
  - "Is a draft kept when the user cancels on contact?"
```

| Key | Meaning |
|---|---|
| `type: step` | A step where the user reads, answers or decides |
| `type: review` | Summary before a final action; `uses` lists every field it shows |
| `type: wait` | The flow waits for another actor or a slow process |
| `type: end` | No forward transitions; `outcome` is `success` or `stopped` (ineligible, cancelled, rejected, saved for later) |
| `uses` | A field the step shows, prefills or reads in a guard |
| `event` | A plain verb: `continue`, `back`, `cancel`, `save-exit`, `resume`, `change`, `submit`, `submit-failed`, `timeout`, or a domain event such as `approved` |
| `guard` | A plain-language condition. Transitions with the same `from` and `event` and a guard end with `guard: else` |
| `returns` | Where Continue goes after this transition, for a change from review |
| `once: true` | A one-time action (submit, pay). Back or reload after it never repeats it |
| `submits` | The fields sent when this transition fires |

Steps and fields describe the journey, not the code: no screen layout, component, route, endpoint or table names.

## Checklist

Walk every path from `start`, the Back and loop edges included.

- [ ] Every step is reachable from `start`, and an `end` step is reachable from every step
- [ ] Every step except `end` has a forward transition, and Back or a way out; a step after a `once: true` transition may have no Back
- [ ] Every guarded `from` and `event` pair ends with `guard: else`
- [ ] Every loop (fix and retry, resubmit after rejection) has a transition that leaves it
- [ ] On every path, each field in `uses` or `submits` is collected on an earlier step of that path
- [ ] No field is collected on two steps of one path, unless the second is a `change` from review
- [ ] Every collected field is used by a later step or submitted; every field has a `why`
- [ ] A review step uses every submitted field and has a `change` transition back to each step it summarises
- [ ] Every transition that loads or submits data has a failure transition
- [ ] Every requirement about the journey names its steps in `reqs`, and every `scenarios.md` journey is a path through the flow
- [ ] Each gap is in `open-questions` and was named to the user
