# `/myspec:feature-quick` — examples

Builds a medium change in one session: a few questions, a one-page `spec.md`, one approval, then tests and code. No tech-spec, no plan, no subagents. The agent picks this route itself when a request fits; you do not have to name the skill.

**Contents**

- [A medium change from request to code](#a-medium-change-from-request-to-code)
- [The user corrects the design before the code](#the-user-corrects-the-design-before-the-code)
- [The change grows into the full pipeline](#the-change-grows-into-the-full-pipeline)

---

## A medium change from request to code

### Setup

A small team tool lists support tickets. There is no way to put a ticket aside for later.

**User**: I want to pin tickets, so that they stay at the top of the list. Don't lose anything.

### Skill flow

#### 1. Name the route

> Medium change: a few questions, a one-page spec, then the code. Say so if you want the full pipeline instead.

It is one capability, it adds one column, and nobody else uses the list's API.

#### 2. Read, then ask

The skill reads the list code, its tests and `index.yaml`. It walks the request through its list of cases (words with two readings, limits, states, repeated actions, order) and asks what the user would want to decide, in one call:

| Question | Options | Answer |
|---|---|---|
| Is a pin for you or for the whole team? | Whole team (Recommended) · Only me | Whole team |
| What happens to the pin when a ticket is closed? | The pin is removed (Recommended) · It stays | The pin is removed |
| Where should I work? | develop · Worktree | develop |

#### 3. Write the spec

`${aiDir}/features/ticket-pins/spec.md`, about 45 lines, `status: draft`, `route: quick`. It also writes `dependencies.md` and the manifest entry with `status: draft`.

#### 4. Get one yes

> It will: pin and unpin a ticket from the list. Pinned tickets come first, newest pin on top. Closing a ticket removes its pin.
> I decided: pinning a pinned ticket changes nothing. There is no limit on the number of pins. A closed ticket cannot be pinned.
> Left out: reordering pins by hand.
> Build it like this?

**User**: Yes, build it.

The spec becomes `approved` and the manifest entry `in-progress`. No code existed before this answer.

#### 5. Build, check, report

One failing test per acceptance criterion, then the code. The skill runs the project's checks and pins a ticket by hand on a copy of the data. It ticks the criteria, sets the manifest entry to `complete` and adds the `CHANGELOG.md` row.

> Pinning works: use the pin button in the list. One decision came up after your yes: the export keeps its old order, because other scripts may read it. Left out: reordering pins by hand. Nothing is committed; the changes are in this checkout.

---

## The user corrects the design before the code

Same project. The approval question of another change says:

> I decided: "this week" starts on Sunday.

**User** picks "Change something": Monday, please.

The skill edits that requirement and its acceptance criterion, shows only this change, and asks again. The correction costs one line in the spec. Nothing has to be rewritten, because there is no code yet.

---

## The change grows into the full pipeline

### Setup

The user asks for saved filters on the ticket list. During the build the skill finds that filters must be shared between teams, and that this needs a permission check.

### Skill flow

Permissions are outside "When it applies", so the skill stops:

> This has grown: shared filters need a permission check. That is a change for the full pipeline. Private filters are built and tested. Should I continue there?

**User**: Yes.

The session answered "develop", so the work so far stays uncommitted in the main checkout (in a worktree, the skill would commit it there). The skill writes the shared filters and the permission check into `spec.md`, sets it back to `draft`, and starts `/myspec:feature-spec-review` on the same `spec.md`. It tells the next stage what it learned and which code exists. That code is reviewed, not rewritten. The feature has no tech-spec yet, so the review's approval leads to `/myspec:feature-tech-spec`.
