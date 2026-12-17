---
title: "Workflow mockups research: UX pattern catalogue"
created: 2026-12-17
---

# 03 - UX patterns for multi-step workflows

Pattern catalogue for `feature-mockup-workflow`. Each pattern: when to use, do/don't, states the mockup set must show, sources.
All URLs below were opened (WebFetch) or seen in search results during this research. Lines marked **[unverified]** are my inference or come only from a search-result snippet.

## Source key

| Key | URL |
|---|---|
| GDS-Q | https://design-system.service.gov.uk/patterns/question-pages/ |
| GDS-CYA | https://design-system.service.gov.uk/patterns/check-answers/ |
| GDS-TASK | https://design-system.service.gov.uk/patterns/complete-multiple-tasks/ |
| GDS-CONF | https://design-system.service.gov.uk/patterns/confirmation-pages/ |
| GDS-ERR | https://design-system.service.gov.uk/components/error-summary/ |
| GDS-VAL | https://design-system.service.gov.uk/patterns/validation/ |
| GDS-BACK | https://design-system.service.gov.uk/components/back-link/ |
| GDS-RADIO | https://design-system.service.gov.uk/components/radios/ |
| NNG-WIZ | https://www.nngroup.com/articles/wizards/ |
| NNG-PROG | https://www.nngroup.com/articles/progress-indicators/ |
| NNG-PD | https://www.nngroup.com/articles/progressive-disclosure/ |
| NNG-DEF | https://www.nngroup.com/articles/the-power-of-defaults/ |
| NNG-EMPTY | https://www.nngroup.com/articles/empty-state-interface-design/ |
| NNG-TRACK | https://www.nngroup.com/articles/status-tracker-progress-update/ |
| W3C-MP | https://www.w3.org/WAI/tutorials/forms/multi-page/ |
| VA-A11Y | https://design.va.gov/templates/forms/accessibility-guidelines |
| CARBON | https://carbondesignsystem.com/components/progress-indicator/usage/ |
| MAT1 | https://m1.material.io/components/steppers.html (Material 1, legacy) |
| ATL | https://atlassian.design/components/progress-tracker/usage |
| SM-OTPP | https://www.smashingmagazine.com/2017/05/better-form-design-one-thing-per-page/ |
| SM-VAL | https://www.smashingmagazine.com/2022/09/inline-validation-web-forms-ux/ |
| MOJ-SAVE | https://mojdigital.blog.gov.uk/2023/10/26/balancing-security-and-usability-to-add-save-for-later-to-moj-forms/ |
| BAY-VAL | https://baymard.com/blog/inline-form-validation (search snippet only) |
| BAY-PAY | https://baymard.com/learn/payment-ux (search snippet only) |
| BAY-ACC | https://baymard.com/blog/accordion-checkout-usability (search snippet only) |

---

## 1. Choose the flow shape: linear wizard vs task list vs single page

**Linear wizard (staged disclosure)**
- Use: novice users, rare tasks (setup, onboarding, application), steps with little overlap, later steps depend on earlier answers. (NNG-WIZ, NNG-PD)
- Don't use: repeated tasks by experts, bulk entry (use a table), tasks where users compare or move data between steps, tasks that can be done in any order. (NNG-WIZ)
- Don't split interdependent steps; users bounce back and forth. (NNG-PD)
- Test step count; a 2-screen version can beat both 1 and many. (NNG-PD)

**Task list (hub-and-spoke)**
- Use: long transactions, several tasks, likely done over more than 1 session, tasks doable in any order. Show at start and at start of each returning session. (GDS-TASK)
- Simplify first: if you can cut tasks, you may not need it. (GDS-TASK)
- Tasks named with a verb; group many tasks into steps ("Check before you start"). (GDS-TASK)
- Statuses: start with 2 (Completed / Incomplete). Optional: Not yet started, In progress, Cannot start yet (grey, not a link), There is a problem (red, only for unavoidable errors). (GDS-TASK)
- Let user mark a task done ("Have you completed this section?" Yes/No) when it has optional questions, long answers, lookups or another person's input. Always allow re-entry to change answers. (GDS-TASK)
- States: all-not-started, mixed, blocked task ("Cannot start yet"), task with problem, all-complete (submit enabled).

**One thing per page**
- Default: 1 question per page (one question may have several fields, e.g. address). Group only when research shows it helps. (GDS-Q, SM-OTPP)
- Server decides next page from answer; easier than show/hide on 1 page. (SM-OTPP)

**Mockup rule for the skill [inference]:** pick the shape first and record why; a wizard mockup for an any-order task, or a task list for a 3-step linear flow, is a design defect.

## 2. Progress indicators and steppers

- Test without one first (GDS-Q). Use for 3+ steps (CARBON, ATL); fewer than 3 → just a Next/Continue button (ATL).
- Max ~6 steps; more → simplify or split into several tasks (ATL).
- Don't use when steps can be done in any order, or when step count changes with conditional logic (CARBON). For variable count use "Step 2 of about 5" / `<progress>` (W3C-MP) or a progress bar (MAT1 mobile: "when steps are inserted based on earlier answers").
- "Question 3 of 9" only if total can be counted reliably; update every page (GDS-Q).
- Labels: 1-2 words, one line, theme-based ("Your details") so they survive branching changes (ATL); verb + noun (CARBON).
- Avoid indicators that show all steps AND allow backward nav AND show current step at once (GDS-Q) - note this conflicts with NNG-WIZ/ATL which recommend clickable visited steps. Choose per audience.
- Linear vs non-linear; editable vs non-editable steps; optional steps labelled "Optional" (MAT1).
- Vertical preferred for reading; horizontal when layout demands (CARBON). Vertical for narrow screens (MAT1).
- **Branching / skipped steps:** no source defines a "skipped" step state. Options seen: theme labels that stay true (ATL), "about N" counts (W3C-MP), progress bar instead of discrete steps (MAT1). **[inference]** Never show a step that will be skipped as "incomplete"; recompute the list when an answer changes the path.
- States per step (CARBON, ATL, MAT1): completed, current, incomplete/unvisited, invalid/error (with message), disabled (not focusable), optional, visited-and-clickable, hover/focus.

## 3. Navigation: Back, Continue/Next, Cancel, Save draft

- Back link top of every question page, before `<main>` (GDS-BACK). Returns to previous page *as last seen* (GDS-Q, GDS-BACK). "Back" for simple journeys; "Go back to [page]" for complex ones (GDS-BACK).
- Never break browser Back (GDS-Q). After a one-time action (payment), show a message instead of letting users repeat it (GDS-Q).
- Don't combine back link with breadcrumbs (GDS-BACK).
- Primary button: GOV.UK says "Continue", not "Next" (GDS-Q); NN/g says label with the next action, not generic "Next" (NNG-WIZ). Final button names the action ("Send your claim form") (GDS-CYA).
- Same button position and wording on every step (VA-A11Y).
- Don't disable the submit/continue button for invalid input; near-total abandonment. Keep enabled, show what's wrong (SM-VAL).
- Linking back to a completed step: save the current step's data first (W3C-MP).
- Cancel: **[unverified - no source fetched gives rules]**. Inference: confirm before discarding entered data; say what is lost; return to the entry point.
- States: back from step 1 (where does it go?), back after branching change, back after irreversible action, cancel confirmation.

## 4. Save and resume

- Let users exit midway and resume without re-entering data; put save where users see it (NNG-WIZ).
- Save automatically and tell users when it saved; signed-in users can leave and return (VA-A11Y).
- "Save and complete later" link on every page of a form → sign-in to resume (GOV.UK One Login, search snippet: https://sign-in.service.gov.uk/documentation/design-recommendations/save-progress) **[unverified]**.
- ONS "Save and sign out" pattern exists (search result: https://service-manual.ons.gov.uk/design-system/patterns) **[unverified]**.
- MoJ save-for-later: email + 1 security question (choice of 3); resume = email link + answer. Rejected email-link-only (shared devices, domestic abuse) and full accounts (too heavy). Goal: saving must be quicker than finishing. Expiry not stated (MOJ-SAVE).
- Test that returning users understand where they are (VA-A11Y). Show task list on return (GDS-TASK).
- Time limits: avoid; if needed, let users extend/turn off, warn before expiry (W3C-MP, VA-A11Y).
- States: "Saved at hh:mm" indicator, save failed, resume landing (where am I), expired draft, session-timeout warning, data changed since draft **[inference]**.

## 5. Review / "Check your answers"

- 1 check page right before confirmation for small/medium flows; per-section check pages for large multi-section flows (GDS-CYA).
- Change link per answer, with hidden text ("Change <i>name</i>") (GDS-CYA). Skipped optional answers shown as "Not provided" (GDS-CYA).
- Change → page pre-filled, looks as last seen; Continue returns to check page; don't make user redo the rest (GDS-CYA, SM-OTPP).
- If the change opens new branch questions, ask them before returning to check page (GDS-CYA). Show only sections that apply (GDS-CYA).
- State that the transaction isn't complete until confirmed (GDS-CYA).
- Run full validation on the review page before submission (VA-A11Y).
- Review page = summary of known facts; no new fees/costs introduced there (BAY, search snippet) **[unverified wording]**.
- Summary card component for several items of the same type (GDS-CYA).
- States: all answered, optional skipped, answer invalidated by later change, submit error (server), new branch question inserted after change.

## 6. Confirmation page

- Reference number if any; what happens next and when; contact details; links to likely next tasks; feedback link; save a record (PDF) (GDS-CONF).
- No interactive items in the green panel (GDS-CONF).
- Handle bookmarked/revisited confirmation URL; offer track / start new / get help (GDS-CONF).
- Put a status-tracker link in the confirmation message (NNG-TRACK).
- Gap: GOV.UK has no guidance for confirmation of a sub-transaction inside a larger task (GDS-CONF).
- **[inference]** Back from confirmation must not resubmit (see GDS-Q one-time action rule).

## 7. Validation timing and error handling

Two schools; the skill should pick one per project and apply it on every step.
- **Submit-time (GOV.UK):** validate when user tries to continue, not on blur or while typing; inline only if research supports (GDS-VAL).
- **Blur-time (Baymard, Smashing):** validate on leaving the field or reaching expected length; never premature (BAY-VAL snippet, SM-VAL).
  - Empty required fields: only on submit. Severe format errors (letters in digits-only): immediately. "Reward early, punish late": clear error as soon as valid; new error on a valid field only after blur. Real-time only for password strength, username availability, char limits (SM-VAL).
- Both: always validate on the server too (GDS-VAL). Re-show page with answers kept (GDS-VAL, VA-A11Y). Never lose data on error (VA-A11Y).
- Don't validate eligibility as an error; route to a "not eligible" page (GDS-VAL).
- Accept spaces/hyphens/etc. unless ambiguous (GDS-VAL).
- Offer an override for "I'm sure I'm right" cases (SM-VAL). Allow "I don't know" where valid (GDS-Q).
- Payment errors shown at the payment step while user has context (BAY-PAY snippet).

**Error summary** (GDS-ERR)
- Top of `main`, below back link, above `<h1>`; heading "There is a problem"; focus moves to it.
- Show even for 1 error; plus inline message per field, same wording.
- Each item links to its field (first field for date/radios/checkboxes).
- Prefix `<title>` with "Error: ". Inline messages have hidden "Error:" prefix.
- VA variant: 1 error → focus the field; several → first error field or summary; keep summary in sync with inline errors (VA-A11Y).
- States per step: pristine, field error, multiple errors with summary, server error (Carbon: inline notification - CARBON), fixed (error cleared).

## 8. Progressive disclosure and conditional questions

- 2 levels max; more confuses (NNG-PD). Clear labelled trigger to reveal (NNG-PD).
- Conditional reveal in radios only for a simple, single-part follow-up; complex → next page (GDS-RADIO).
- Reveal questions only, not other content; error for unanswered revealed question linked to the parent question (GDS-RADIO).
- Reveal/hide is not always announced to screen readers (WCAG 4.1.2 risk) (GDS-RADIO).
- Defer data needed only at the end (e.g. payment) (NNG-PD).
- **[inference]** Mockup set must show each branch value and what happens to answers in a branch the user later leaves (kept hidden? discarded? shown on review?).

## 9. Defaults and pre-fill

- Preselect when the common value is known, it saves work and errors, or it shows the expected answer (NNG-DEF).
- Don't preselect when no clear common value, when it is the priciest option, or by accident (first in list) (NNG-DEF).
- Ask each piece of info once; pre-fill or carry forward when needed again (GDS-Q).
- Reuse prior selections as defaults on next use (NNG-WIZ).
- Mark optional fields "(optional)"; no asterisks for required (GDS-Q).

## 10. Keeping context across steps

- Each step self-sufficient; don't make users fetch info from elsewhere (NNG-WIZ).
- Repeat overall instructions on every step (W3C-MP). Section name as caption above heading (GDS-Q).
- Order summary visible on desktop, collapsible on mobile without leaving flow (Baymard search snippet) **[unverified]**.
- Accordion flows: show a summary of each completed step, not only its header (BAY-ACC snippet).
- Mark completed steps so users don't have to remember them (NNG-WIZ).

## 11. Step states: empty, loading, error, success

- Empty: never blank; say what will appear and how to fill it; give a direct action (NNG-EMPTY). Show "no records" only after loading ends (NNG-EMPTY).
- Loading: feedback immediately; indicator for >1 s; spinner 2-10 s; percent-done for >10 s or for N-of-M items; allow cancel on long waits; no "don't click again" warnings - show the click was accepted (NNG-PROG).
- Saved/success between steps: short feedback message only if there is a long delay between steps (MAT1). Autosave notice (VA-A11Y).
- Error: inline + summary (section 7); server error inline notification (CARBON).
- **[inference]** Each step in the mockup set needs: default, loading (lookups, async next-step), validation error, server error, and the data-dependent empty case (e.g. "no addresses found").

## 12. Long-running and multi-actor workflows

- Status tracker (pull): latest update first and prominent; dated history; plain words, no internal codes; expected wait time; vertical layout on mobile; same data as support staff see (NNG-TRACK).
- Progress updates (push): on status change; offer both tracker and notifications; deep link to own record without extra login; user chooses channel/frequency; opt-out (NNG-TRACK).
- Long quiet periods: send periodic small updates with next steps (NNG-TRACK).
- Task list "Cannot start yet" for a task blocked on another task; let user mark done when it depends on another person (GDS-TASK).
- Per-section check pages when different people complete different sections - test it (GDS-CYA).
- Approval status models (search results only, **[unverified]**, not design-system sources): pending until decision or timeout (https://docs.temporal.io/design-patterns/approval); multi-approver = waiting until all approve, one reject → rejected (https://help.hcl-software.com/devops/plan/3.0.3/oxy_ex-1/com.ibm.rational.clearquest.schema.ec.doc/topics/c_approvals.html); "Pending your approval" view, reminders only to active approver (https://help.planradar.com/hc/articles/31373315559837).
- **[inference]** Mockups need one screen per actor per state: submitter waiting, approver inbox, approver decision (approve/reject/request changes), submitter after rejection (edit and resubmit), timeout/expired.

## 13. Accessibility checklist for steps

- `<title>`: progress first, then step name, then site: "Step 1 of 3: Contact details | Shop"; repeat in `<h1>` (W3C-MP). "Error: " prefix on error (GDS-ERR).
- Unique heading per step; no reused headings (GDS-Q, VA-A11Y).
- On step change (incl. Back): move focus to the step heading (`tabindex="-1"`), treat as new page load (VA-A11Y; https://design.va.gov/accessibility/focus-management seen in search). Don't combine focus move and aria-live for the same change (search snippet, https://web.dev/managed-focus) **[unverified]**.
- Step indicator: `<ol>`, hidden "Completed:"/"Current:" text, completed steps are links (W3C-MP). Disabled steps not focusable (CARBON). Arrow keys between steps in interactive Carbon indicator (CARBON).
- `<fieldset>`/`<legend>` for groups (W3C-MP). Hidden text on Change links (GDS-CYA).
- No timeouts, or extendable (W3C-MP, WCAG 2.2.1). Avoid range sliders without non-drag alternative (GDS-Q).
- `novalidate` on forms, no `required` attribute (GDS-VAL - GOV.UK specific choice).

## 14. Mobile

- Vertical stepper for narrow screens; mobile stepper variants: text, dots (few steps), progress bar (many or inserted steps) (MAT1).
- Vertical status timeline on mobile (NNG-TRACK).
- Summary collapsible on mobile (Baymard snippet, **[unverified]**).
- One thing per page suits small screens and screen readers (SM-OTPP).
- Two-thirds layout for check answers keeps Change links near content for magnifier users (GDS-CYA).

---

## Cross-cutting rules most relevant to "holes" in per-screen mockups [synthesis]

1. Every step has an entry (how you got here), exit forward, exit back, and cancel/save; each must lead to a drawn screen.
2. Every branch answer has a drawn next step; progress indicator and review page agree with the branch.
3. Change from review returns to review, and inserts any new branch questions first.
4. Every async action has loading, success, and failure states drawn.
5. Every one-time action (pay, submit) has a guard against Back/resubmit.
6. Every actor in a multi-actor flow has a screen for each status they can see.
7. Same button labels, positions, heading pattern, and validation timing on every step.
8. Resume lands on a defined screen (task list or last step) with saved data shown.
