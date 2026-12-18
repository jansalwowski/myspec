# `/myspec:feature-mockup` — examples

Builds spec-validation mockups under `${aiDir}/features/{feature}/mockups/`: static, design-system-default surfaces that prove a spec's flows before technical design. Technology-agnostic — file format, component library, and verify/preview commands come from the `.myspec.json` `mockups` block and `${aiDir}/conventions/mockup-design.md`. Every surface must trace to a spec AC, or to a REQ ID when `spec.md` is still in the brief stage (`stage: brief`); real code or schema needs go to a handoff list, never into the mockup session. `--explore` builds rough, greyscale wireframes in `exploration/` instead, before the spec is settled, and writes the user's picks back into `spec.md`. `--flow` builds one screen per step of the feature's `flow.yml` and checks the links and shared values between them with `lib/flow-check.mjs`.

> **Related**: Configured by `/myspec:setup mockup`. Requires an approved spec from [feature-spec.md](feature-spec.md). Reviewed by [feature-mockup-review.md](feature-mockup-review.md); handoffs route to [feature-update.md](feature-update.md) or [feature-tech-spec.md](feature-tech-spec.md).

**Contents**

- [First mockups for an approved spec (configured project)](#first-mockups-for-an-approved-spec-configured-project)
- [Unconfigured project — graceful degradation](#unconfigured-project--graceful-degradation)
- [Scope-creep flagged, schema need routed to handoff](#scope-creep-flagged-schema-need-routed-to-handoff)
- [Brief-stage spec: surfaces trace to REQ IDs](#brief-stage-spec-surfaces-trace-to-req-ids)
- [Explore mode before there is a spec](#explore-mode-before-there-is-a-spec)
- [Flow mode for a multi-step application](#flow-mode-for-a-multi-step-application)

---

## First mockups for an approved spec (configured project)

### Setup

`billing-portal` has an approved `spec.md` (AC1–AC9: invoice list, invoice detail, payment-method management). The project ran `/myspec:setup mockup`: Vue SFC mockups, a `@corp/ui` component library, `verify`/`preview`/`compileCheck` commands recorded, `siblingRoots: ["apps/web/src/components"]`.

### Invocation

```
/myspec:feature-mockup billing-portal
```

### Skill flow

1. **Silent recon** — reads `mockup-design.md` (two *Repeated user feedback* rules), the spec, the schema slice for `Invoice`/`PaymentMethod` (copies the real `InvoiceStatus` enum), the `@corp/ui` export index, and sweeps `apps/web/src/components` — finds `admin/PaymentMethodList.vue` as a sibling for one planned surface. Picks the most-recent project mockup as the structural reference.
2. **Dossier** — one batched `AskUserQuestion` (audience: end-user · style: match reference · devices: desktop+mobile · intent: "customers can't find historical invoices"). User accepts all four proposals.
3. **Inventory** — numbered list, each entry with Source AC, sibling, and states:

   > 1. `InvoiceList.vue` — AC1–AC3 · sibling: greenfield · states: empty / loading / error / success
   > 2. `InvoiceDetail.vue` — AC4–AC6 · sibling: greenfield · states: success only (per spec)
   > 3. `PaymentMethods.vue` — AC7–AC9 · sibling: `admin/PaymentMethodList.vue` · states: empty / success

   User confirms "go".
4. **Build loop** — per file: write (inline `interface Invoice` mirroring the schema, realistic seed data, one primary CTA, `href="#mock-path"` navigation), then `verify` (exit 0), `compileCheck` (200), and the phone-width check: the bare frame URL at 375 px, the overflow assertion run in every state and content variant (`overflow: false`), and a screenshot read for stacked chip rows, split badges and collapsed text columns. The first render of `InvoiceList.vue` showed the status filter chips wrapping into three rows; the row now scrolls horizontally on phones. Emits `InvoiceList.vue · verify ✓ · compile ✓ · phone ✓` per file. `InvoiceList.vue`'s four states come from a `controls: state=success|loading|empty|error` title-header line: the preview toolbar switches them outside the frame, and the mockup reads `new URLSearchParams(window.location.search).get('state')`, falling back to `success`. No state toggle is rendered inside the mockup.
5. **Iterate** — user: "invoice rows need the amount right-aligned" → edit, re-verify that file only.
6. **Wrap up** — no correction repeated 2×, so rule extraction is skipped silently; commit prompt (`mockup(billing-portal): 3 surfaces — InvoiceList, InvoiceDetail, PaymentMethods`); handoff list is empty.

---

## Unconfigured project — graceful degradation

### Setup

A Rails monolith with myspec initialized but no `mockups` block and no `mockup-design.md`. The user wants to visualize a `search-filters` spec anyway.

### Invocation

```
/myspec:feature-mockup search-filters
```

### Skill flow

1. Announces: **"no mockup configuration — universal guards only; run `/myspec:setup mockup` to configure."**
2. Scaffolds `${aiDir}/conventions/mockup-design.md` with empty section headings so wrap-up rule extraction has a home.
3. No frontend component format is detectable, so mockups are authored as self-contained `.html` files with the title-header comment block.
4. Universal guards still hold: AC traceability in the inventory, one primary CTA, confirmation modal for the "Clear all filters" destructive action, link-based navigation.
5. Verify / compile-check / audit steps are **skipped with a note** — the wrap-up summary states which checks did not run.
6. Wrap-up ends by recommending `/myspec:setup mockup` and, since no preview tooling exists, opening the HTML files directly in a browser.

---

## Scope-creep flagged, schema need routed to handoff

### Setup

Same `billing-portal` project. During iteration the user asks: "add an auto-pay toggle to PaymentMethods" — but no AC in `spec.md` covers auto-pay, and mid-session they note the mockup needs a `PaymentMethod.isDefault` flag the schema lacks.

### Skill flow

1. **Auto-pay toggle** — the skill checks the spec: no AC covers it. Per the spec-AC traceability guard it does not build the surface:

   > Auto-pay isn't covered by any AC in `spec.md` — building it would be scope creep. Options: (a) drop it, (b) route to `/myspec:feature-update` to add the requirement first. Which?

   User picks (b); the item goes to the handoff list, the mockup stays unchanged.
2. **`isDefault` flag** — a schema need. The skill does **not** invent the field in the inline mock beyond what a spec AC implies, and does not touch the schema. Appends to the handoff list.
3. **Wrap up** prints:

   > ## Real changes surfaced during mockup work
   >
   > 1. **Auto-pay requirement** — user wants an auto-pay toggle; spec has no covering AC
   >    → Hand off to: `/myspec:feature-update` (new requirement)
   > 2. **`PaymentMethod.isDefault`** — default-method indicator needs a schema field
   >    → Hand off to: `/myspec:feature-tech-spec` (data-model change)

Both items leave the session as documentation, not code — the mockup session never edits production files.

---

## Brief-stage spec: surfaces trace to REQ IDs

### Setup

`invoice-reminders` has a `spec.md` in the brief stage: frontmatter with `status: draft` and `stage: brief`, five one-line requirements (REQ-001 to REQ-005), no User Stories and no Acceptance Criteria yet. The user wants high-fidelity mockups before the full spec is written.

### Invocation

```
/myspec:feature-mockup invoice-reminders
```

### Skill flow

1. **Brief mode** — the skill reads `stage: brief`, says it will trace surfaces to REQ IDs, and runs the normal recon and dossier.
2. **Inventory** — each entry carries a **Source REQ** instead of a Source AC:

   > 1. `ReminderSettings.html` — REQ-001, REQ-002 · sibling: greenfield · states: success / error
   > 2. `ReminderPreview.html` — REQ-003 · sibling: greenfield · states: success only

3. **Scope creep** — the user asks for a "snooze reminders for this customer" toggle. No REQ covers it. The skill offers to drop it, or to add it to the brief. The user confirms adding it, and the brief gets `6. REQ-006: Snooze reminders per customer`.
4. **Variant pick** — `ReminderSettings` was built as A (one page) and B (two steps). The user picks A in `/myspec:visualize-options`, and the skill appends to the brief's Open Questions:

   > - [decision] Reminder settings on one page, not a two-step form (user)

5. **Wrap up** — the commit stages `mockups/**` and `spec.md`, since the session appended a decision line. The skill recommends `/myspec:feature-spec invoice-reminders` to complete the spec before `/myspec:feature-tech-spec`.

`/myspec:feature-mockup-review invoice-reminders` later traces the same REQ IDs: a REQ in no mockup is the Critical finding, not a missing AC.

---

## Explore mode before there is a spec

### Setup

The user has only an idea: "a page where support staff see every overdue invoice and nudge the customer". There is no `${aiDir}/features/overdue-queue/` folder yet.

### Invocation

```
/myspec:feature-mockup --explore overdue-queue
```

### Skill flow

1. **No spec needed** — the skill works from the user's words. It skips the design-system recon, the reuse audit, the catalog skim and `verify` / `compileCheck`.
2. **Dossier** — one `AskUserQuestion` with three questions: audience (support staff), devices (desktop), and what to explore (layout). There is no style question.
3. **Build** — three greyscale HTML files in `${aiDir}/features/overdue-queue/exploration/`: `queue-a.html` (table with a side panel), `queue-b.html` (cards grouped by age), `queue-c.html` (inbox list with a detail pane). Each starts with an "Exploration, not a design" banner and shows its empty, error and full states side by side. The invented `days_overdue` field is marked `(guess)`. Content is realistic: customer names, amounts and dates, no Lorem ipsum.
4. **Pick** — `/myspec:visualize-options` shows the three variants side by side. The user picks C and asks for the "Send reminder" action in the detail pane. The skill edits `queue-c.html` only.
5. **Wrap up** — there is no `spec.md`, so the skill shows and then writes a brief-stage one: Overview, Goals, three REQ lines, Out of Scope, and Open Questions with the session's lines:

   > - [decision] Inbox list with a detail pane, not a table or cards (user)
   > - [assumption] Each overdue invoice has a days-overdue count (inferred)

   It adds an `index.yaml` entry with `status: draft`, says that `exploration/` (throwaway), the new `spec.md` and the `index.yaml` entry are all uncommitted, and recommends `/myspec:feature-mockup overdue-queue` for high-fidelity mockups or `/myspec:feature-spec overdue-queue` to complete the spec. The later high-fidelity run may cite the picked layout, but never imports or copies the exploration files.

---

## Flow mode for a multi-step application

### Setup

`${aiDir}/features/loan-application/` has an approved `spec.md`, `scenarios.md`, and a `flow.yml` that `/myspec:feature-spec loan-application flow` wrote: 8 steps (`eligibility`, `income`, `contact`, `review`, `approval` as a `wait` step, and the end steps `done`, `not-eligible` and `cancelled`), with a guarded transition from `eligibility` on age.

### Invocation

```
/myspec:feature-mockup loan-application --flow
```

Without `--flow`, the skill sees `flow.yml` in Phase 1 and asks once: build the whole flow with `--flow` (Recommended) or only the surfaces asked for.

### Skill flow

1. **Check the flow** — `node lib/flow-check.mjs …/flow.yml` exits 3 with one finding:

   ```
   R9 review: "submit" submits but has no "submit-failed"
     path: eligibility → income → contact → review
     fix: add review --submit-failed--> to the step that shows the error
   ```

   The skill stops and routes it to `/myspec:feature-spec loan-application flow`. The user adds the failure case to the spec, the flow is rewritten, and the check exits 0.
2. **Recon and dossier** — as in the default mode, plus one question because `eligibility` has a guard: answers from a branch the user leaves are cleared and left off review (Recommended).
3. **Inventory** — one entry per step, with its controls and states. `review` lists `submit → approval`, `back → contact`, a `change` to each of the 3 collecting steps, and an `error` state for `submit-failed`. `approval` lists only `withdraw`, because the approver fires its forward events.
4. **Fixture** — `mockups/flow-fixture.json` holds one value per field (`"income": "4 500 EUR"`) and 2 paths with personas: `approved` (Ana, 34) and `too-young` (Tom, 16). Together they take every forward transition.
5. **Build** — 8 files, `eligibility.html` to `cancelled.html`, through the normal per-file loop. Each control carries `data-flow="{event}"` and links to `#{target-step}`. `eligibility.html` has one `continue` control for both guarded transitions, linked to `#income`, the `else` target.
6. **Check the screens** — `flow-check.mjs … --mockups …/mockups` exits 3:

   ```
   R21 review: review.html does not show "income" as "4 500 EUR"
     fix: show the fixture value of "income" exactly as written in flow-fixture.json
   ```

   The screen wrote `4,500 EUR`. The skill copies the fixture value, and the rerun exits 0.
7. **Wrap up** — commit `mockup(loan-application): 8-step flow — eligibility, income, contact, review, approval, done, not-eligible, cancelled`, with `flow-fixture.json` staged next to the screens.
