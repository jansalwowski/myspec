---
title: "Workflow mockups research: common issues and failure modes"
created: 2026-12-17
---

# 02 - Common issues and failure modes in multi-step workflows and forms

Scope: wizards, multi-stage forms, checkout, onboarding, approval flows.
Format per issue: **Name** - symptom | example | source.
"[derived]" = from the brief or by inference; no source seen that states it directly.
"[unverified]" = seen only in a search summary, page not opened.

## 0. Numbers: why people abandon

- Average cart abandonment: 70.22% (unweighted mean of 50 studies, 2006-2025). https://baymard.com/blog/cart-abandonment-rate
- 42% of US shoppers abandon because "just browsing". The rest, Baymard survey (sample size and year not shown on the page):
  - 40% extra costs too high (shipping, tax, fees)
  - 20% delivery too slow
  - 19% did not trust site with card data
  - 18% site wanted an account
  - 17% checkout too long or complicated
  - 17% website had errors or crashed
  - 13% returns policy
  - 12% could not see or calculate total cost up front
  - 10% card declined
  - 9% not enough payment methods
  - Source: https://baymard.com/blog/cart-abandonment-rate
- Field count: average US checkout shows 23.48 form elements (14.88 fields). Baymard ideal: 12-14 elements (7-8 fields). Same URL. The checkout guide gives 19.9 elements: https://baymard.com/learn/checkout-flow-ux-optimization (figures differ by benchmark edition).
- Benchmark of 60 top sites: average 39 checkout improvement areas per site. https://baymard.com/blog/cart-abandonment-rate
- Better checkout design alone could raise conversion by about 35% (Baymard estimate) [unverified, search summary]. https://baymard.com/research-articles/ecommerce-checkout-usability-report-and-benchmark
- 59% of e-commerce sites break at least 1 of 4 Back-button expectations; Baymard saw this directly cause abandonment. https://baymard.com/blog/back-button-expectations
- 31% of sites have no inline validation; 98% use generic error messages. https://baymard.com/learn/checkout-flow-ux-optimization (other Baymard pages say 32% / "40% don't have it, 20% get it wrong" [unverified]).
- 68% of sites send users backward through the flow to edit from the review step [unverified, search summary]. https://baymard.com/guidelines/552-enabling-users-to-edit-previously-entered-data
- 62% of sites do not make guest checkout the most prominent option. https://baymard.com/learn/checkout-flow-ux-optimization
- Zuko: 6 categories of form abandonment: (1) not motivated, (2) unwilling to give the data, (3) unable to give it now (does not have passport number, income at hand), (4) broken form / UX bug, often on one device or one path only, (5) field too intimidating, (6) field sends users elsewhere (promo code). Abandoners spent ~20 s in promo field vs ~3.5 s for completers. https://www.zuko.io/blog/form-abandonment-tracking-how-to-measure-it-and-improve-it
- "81% have abandoned a form after starting" (The Manifest) and "29% abandon over security concerns" [unverified, roundups only; often misattributed to Formisimo]. https://themanifest.com/industry-data/6-steps-avoiding-online-form-abandonment
- Form abandonment roughly 32-34% of starters (Zuko/FormAssembly completion data, via CrazyEgg roundup) [unverified]. https://www.crazyegg.com/blog/form-statistics/
- Insurance forms: 41% completion (Zuko) [unverified, search summary]. https://www.zuko.io/industries/insurance

## 1. Structure and navigation

- **Dead end** - a screen with no forward, back or exit action. | Error or ineligible state with no way out; confirmation with no next link. | GOV.UK question pages require back link + heading + continue on every page: https://design-system.service.gov.uk/patterns/question-pages ; confirmation must link to next steps: https://design-system.service.gov.uk/patterns/confirmation-pages/
- **No Back / Back only via tabs** - no explicit previous-step control. | Mini configurator: no Back button, users had to use tabs. | https://www.nngroup.com/articles/wizards/
- **Browser Back breaks the flow** - Back skips steps or leaves the flow. | Foot Locker single-URL accordion checkout: Back sent user to cart, typed address and payment lost, user left. | https://baymard.com/blog/back-button-expectations
- **Back after a one-time action** - Back after payment lets the action repeat. | Fix: Back works but shows a sensible message, never a second payment. | https://design-system.service.gov.uk/patterns/question-pages
- **Overlay/modal step not in history** - Back closes the whole flow, not the overlay (37% of sites). | Address-picker overlay inside checkout. | https://baymard.com/blog/back-button-expectations
- **Unreachable step** - a screen exists but no path leads to it. [derived] Related: NN/g says enforce clear sequential order so steps are not skipped or picked out of order. https://www.nngroup.com/articles/wizards/
- **Branch with no screen** - a branching answer leads to a path nobody designed. | "Other" or "No" option with no follow-up page. [derived] GOV.UK: branching must be planned so users only answer relevant questions; one thing per page makes branching and loops easier. https://www.gov.uk/service-manual/design/form-structure ; https://smashingmagazine.com/2017/05/better-form-design-one-thing-per-page
- **Non-linear / looping flow** - sub-steps or jumps that leave users lost. | Baymard article "Why Your Checkout Process Should Be Completely Linear" (title only seen). https://baymard.com/blog/checkout-process-should-be-linear
- **Eligibility asked last** - users fill many steps, then learn they cannot use the service. | Fix: ask eligibility questions first. | https://www.gov.uk/service-manual/design/form-structure
- **No cancel or exit / no save-and-exit** - user who must stop loses work and must click through again. | NN/g: "Allow users to exit the wizard midway and save state." | https://www.nngroup.com/articles/wizards/
- **Step needs data from outside the flow** - step asks for data the user does not have, or that lives elsewhere in the app. | Mint asked for a credit score from another part of the app; Zuko category 3 "unable to provide now". | https://www.nngroup.com/articles/wizards/ ; https://www.zuko.io/blog/form-abandonment-tracking-how-to-measure-it-and-improve-it
- **Weak step labels** - "Next"/"Previous" with no scent of what comes. | Fix: label steps descriptively. | https://www.nngroup.com/articles/wizards/
- **Wizard for a frequent task** - higher interaction cost, frustrates experts; modal wizard blocks the app. | https://www.nngroup.com/articles/wizards/
- **Too many fields on one step / too many steps** - 17% abandon for "too long or complicated". | https://baymard.com/blog/cart-abandonment-rate

## 2. Data

- **Asked twice (redundant entry)** - same info required again in the same process. | Corporate ID in step 1 must be pre-filled in step 3; "billing = delivery" option. WCAG 3.3.7 (Level A): must be auto-populated or selectable; browser autofill does not count. Exceptions: essential, security, no longer valid. | https://www.w3.org/WAI/WCAG22/Understanding/redundant-entry.html ; GOV.UK "only ask for a piece of information once within a single journey": https://design-system.service.gov.uk/patterns/question-pages
- **Data lost on Back** - going back and forward clears fields. | SAP: changes, Back, then Next must keep the changes [search summary]. https://blogs.sap.com/2009/12/03/designing-guided-activities-wizards/ ; Instacart user afraid Back would erase cart [search summary]: https://baymard.com/research-articles/accordion-style-checkout
- **Data lost on error** - fields cleared after a validation error. | Retyping a 16-digit card number after a typo elsewhere: "one of the most damaging UX failures". | https://baymard.com/learn/checkout-flow-ux-optimization
- **Data lost on refresh / timeout / close** - no autosave. | GOV.UK: one thing per page lets you save answers automatically as they go. | https://www.gov.uk/service-manual/design/form-structure
- **Change link loses the answer** - clicking Change shows an empty field. | GOV.UK prototype kit: by default the answer does not appear; must be pre-filled. | https://prototype-kit.service.gov.uk/docs/make-first-prototype/let-user-change-answers ; https://design-system.service.gov.uk/patterns/check-answers
- **Step uses data never collected** - a later step or the summary shows or depends on a field no earlier step asks for. [derived] Related: NN/g "wizard steps should be self-sufficient"; question protocol lists each needed item and why. | https://www.nngroup.com/articles/wizards/ ; https://www.gov.uk/service-manual/design/form-structure
- **Collected but never used** - question with no purpose. | GOV.UK: only add a question if you know why you need it and what you will do with it (question protocol). | https://www.gov.uk/service-manual/design/form-structure
- **Stale dependent answers after edit** - changing an earlier answer leaves later answers invalid, or skips new required questions. | GOV.UK: if a change needs more questions, ask them before returning to check answers; show only relevant sections. Invalidation of other answers is not covered in detail. | https://design-system.service.gov.uk/patterns/check-answers
- **Cross-step comparison impossible** - user needs data from step 2 to decide on step 4, but cannot see it. | Expensify hid expense details the user needed. | https://www.nngroup.com/articles/wizards/
- **Sensitive or unexplained request** - users refuse (phone number in checkout). | Zuko category 2; GOV.UK "make it clear why you're asking". | https://www.zuko.io/blog/form-abandonment-tracking-how-to-measure-it-and-improve-it ; https://design-system.service.gov.uk/patterns/question-pages

## 3. Validation

- **Validation only at the end** - all errors appear on the last step; user must go back through steps. | Smashing 2024: waiting until the last step to report errors ruins the experience [search summary]. https://smashingmagazine.com/2024/12/creating-effective-multistep-form-better-user-experience/
- **No inline validation** - 31% of sites. | https://baymard.com/learn/checkout-flow-ux-optimization
- **Premature validation** - error shows while typing or on focus of an empty field. | ZIP error while still typing; "Invalid email" on first key. NN/g: wait until user leaves the field. | https://www.nngroup.com/articles/errors-forms-design-guidelines/ ; https://smashingmagazine.com/2022/09/inline-validation-web-forms-ux/
- **Generic error text** - "Invalid input". 98% of sites. Fix: specific, adaptive messages ("ZIP code is too short"). | https://baymard.com/learn/checkout-flow-ux-optimization
- **Error not identified in text** - form re-shows without a message, or uses color only. WCAG 3.3.1 (A): item identified and error described in text. 3.3.3 adds how to fix. | https://www.w3.org/WAI/WCAG22/Understanding/error-identification.html ; NN/g: do not rely on color, add icon. https://www.nngroup.com/articles/errors-forms-design-guidelines/
- **Error summary only** - summary at top with no message by the field forces search. | https://www.nngroup.com/articles/errors-forms-design-guidelines/
- **Error far from the field** - accordion checkout: users scrolled up and down to fix errors (Boots.com). | https://smashingmagazine.com/2017/05/better-form-design-one-thing-per-page
- **Submit fails silently** - high drop at Submit usually means users try and fail [search summary]. https://www.zuko.io/blog/form-abandonment-tracking-how-to-measure-it-and-improve-it
- **No review before commit** - legal or financial submission with no confirm, check or undo. WCAG 3.3.4 (AA): reversible, or checked, or reviewable before final submit. | https://www.w3.org/WAI/WCAG22/Understanding/error-prevention-legal-financial-data.html
- **System errors / crashes** - 17% abandon; card declined 10%. | https://baymard.com/blog/cart-abandonment-rate

## 4. State (progress, session, resume)

- **Progress indicator lies with branches** - "Step 3 of 9" wrong once a branch skips or adds steps. | GOV.UK: start without an indicator; "Only include the total number of questions if you can do so reliably"; indicators make conditional sections hard. | https://design-system.service.gov.uk/patterns/question-pages
- **Progress indicator not 1:1 with steps** - hidden or grouped steps confuse users. | https://baymard.com/learn/checkout-flow-ux-optimization ; W3C: use `<progress>` when step count depends on input. https://www.w3.org/WAI/tutorials/forms/multi-page/
- **No completed-step state in indicator** - user cannot tell what is done. | Mini tabs. https://www.nngroup.com/articles/wizards/
- **Horizontal stepper overflows** - more than 6 steps, breaks on small screens. | Visa; Ontario [search summary]. https://design.visa.com/patterns/wizard/usage/ ; https://designsystem.ontario.ca/components/detail/step-indicator.html
- **Silent session timeout** - user loses data after inactivity. WCAG 2.2.1 (A): turn off, adjust (10x), or warn with at least 20 s to extend, at least 10 times. WCAG 2.2.6 (AAA): warn of inactivity duration at start unless data kept over 20 hours. Server redirect on timeout is failure F58. | https://www.w3.org/WAI/WCAG22/Understanding/timing-adjustable.html ; https://www.w3.org/WAI/WCAG22/Understanding/timeouts.html
- **Timeout pattern missing** - DWP: warn at least 2 min before, modal, unlimited extensions; Home Office / MOJ: 25 min idle + 5 min countdown, then a page that explains the timeout [search summaries]. | https://design-system.dwp.gov.uk/patterns/manage-a-session-timeout ; https://design-patterns.service.justice.gov.uk/components/timeout-warning
- **No save-and-resume** - long flow must be done in one sitting; returning user starts over. | NN/g save state; ONS "Save and sign out" [search summary]; Smashing: returning users go straight to "check and confirm" after saved steps. | https://www.nngroup.com/articles/wizards/ ; https://smashingmagazine.com/2017/05/better-form-design-one-thing-per-page
- **Resume loses context** - even with saved data, users must rebuild context. | https://www.nngroup.com/articles/wizards/
- **Account wall mid-flow** - forced registration; 18% abandon. | https://baymard.com/learn/checkout-flow-ux-optimization

## 5. Feedback (review, confirmation, "what happens next")

- **No edit path from review** - user must click back through every step. 68% of sites send users backward [unverified]. Fix: edit link per group, inline or overlay edit, return straight to review. | https://baymard.com/learn/checkout-flow-ux-optimization ; https://baymard.com/guidelines/552-enabling-users-to-edit-previously-entered-data
- **Change does not return to review** - after a Change, user is pushed through the rest of the flow. GOV.UK: Continue returns to check answers; "They should not need to go through the rest of the transaction again." | https://design-system.service.gov.uk/patterns/check-answers
- **Skipped optional answers vanish from review** - show "Not provided". | https://design-system.service.gov.uk/patterns/check-answers
- **Review mistaken for confirmation** - users left without placing the order; fix: prominent "Place Order" above fold (23% get it wrong) [search summary]. | https://baymard.com/checkout-usability/benchmark/step-type/order-review
- **New facts at review** - fees or costs first appear on review; destroys trust. 40% abandon for extra costs, 12% for no total up front. | https://baymard.com/learn/checkout-flow-ux-optimization
- **Broken confirmation** - missing reference number, what happens next and when, contact, next links, feedback link, way to save a record. Bookmarked confirmation must still respond helpfully. | https://design-system.service.gov.uk/patterns/confirmation-pages/
- **Review/save control out of sight** - Mini "Review & Save" at top, far from focus. | https://www.nngroup.com/articles/wizards/

## 6. Accessibility

- **Focus not moved on step change** - screen reader user stays at old position or at page top with no announcement. Fix: focus the new step's unique heading (VA) or first input (Visa); sources differ. | https://design.va.gov/accessibility/focus-management ; https://design.visa.com/patterns/wizard/accessibility/ [search summaries]
- **Step not announced** - title and heading lack "Step 2 of 4"; W3C: put step info first in `<title>` and repeat in heading. | https://www.w3.org/WAI/tutorials/forms/multi-page/
- **Current step not exposed** - no `aria-current="step"` or hidden "completed/current" text in step list. | https://www.w3.org/WAI/tutorials/forms/multi-page/ ; https://ezud.com/accessible-multi-step-wizard-forms/ [search summary]
- **Errors not announced / focus not moved to errors** - fix: focus error summary or first invalid field, link each error to its field, `aria-invalid`. Focus moves can override `aria-live`. | https://design.va.gov/templates/forms/accessibility-guidelines ; https://accessibility.arizona.edu/web-apps/focus-management [search summaries]
- **Change links not distinguishable** - many "Change" links with the same name; fix: hidden text naming each answer. | https://design-system.service.gov.uk/patterns/check-answers
- **Interactive elements in confirmation panel** - not accessible in the GOV.UK green panel. | https://design-system.service.gov.uk/patterns/confirmation-pages/
- **Animated progress element** - some OS animate `<progress>`, can fail WCAG 2.2.2. | https://www.w3.org/WAI/tutorials/forms/multi-page/
- **Instructions only on step 1** - W3C: repeat overall instructions on every page; mark optional steps and allow skipping. | https://www.w3.org/WAI/tutorials/forms/multi-page/
- **Redundant entry, timeouts** - see sections 2 and 4 (WCAG 3.3.7, 2.2.1, 2.2.6) - these hit cognitive and memory disabilities hardest.

## 7. Mobile

- **Keyboard hides key option** - guest checkout low on page hidden by mobile keyboard. | https://baymard.com/learn/checkout-flow-ux-optimization
- **Wrong input keyboard** - no numeric keypad for phone/ZIP. | same URL
- **Primary action below the fold** on payment step. | same URL
- **Back used to close overlays** - mobile users rely on Back more (close buttons hard to tap). | https://baymard.com/blog/back-button-expectations
- **Long pages with many questions** - more scrolling, CTA below fold; one thing per page helps. | https://smashingmagazine.com/2017/05/better-form-design-one-thing-per-page
- **Device- or path-specific breakage** - Zuko: some field problems affect only certain devices, browsers or form paths. | https://www.zuko.io/blog/form-abandonment-tracking-how-to-measure-it-and-improve-it

## 8. Cross-screen consistency (the main gap with per-screen mockups)

- **Review does not match entry screens** - summary shows fields, labels or order that differ from what was asked; or shows a value nobody collected. [derived] GOV.UK: answers pages should look the same as when the user last used them. https://design-system.service.gov.uk/patterns/check-answers
- **Button position moves between steps** - disorients. Visa: keep buttons in a consistent place across steps [search summary]. https://design.visa.com/patterns/wizard/usage/
- **Price/total changes between steps** - new costs at review. https://baymard.com/learn/checkout-flow-ux-optimization
- **Indicator labels differ from step headings** - [derived]; NN/g says label steps descriptively; W3C says repeat step info in heading. https://www.nngroup.com/articles/wizards/ ; https://www.w3.org/WAI/tutorials/forms/multi-page/
- **Inconsistent "Back" meaning** - in-page Back, browser Back and step-indicator links go to different places. https://baymard.com/blog/back-button-expectations ; https://design-system.service.gov.uk/patterns/question-pages
- **Inconsistent validation timing or error style per step** - [derived]; each screen designed alone picks its own pattern.
- **Branch screens designed but not wired** - [derived]; each mockup is valid alone but the graph has holes (unreachable, dead end, missing branch, data used before collected). This is the gap the new skill targets.

## Candidate checks for a workflow validator (derived from the above)

- Every screen: has forward or terminal action, Back (except first), exit/save. 
- Every branching answer: has a target screen; every screen reachable from start; every path reaches a terminal screen.
- Data map: each field collected once; each field read later is collected earlier on every path to the reader; no field collected but unused.
- Review screen: lists every collected field (or "Not provided"), each group has Change; Change returns to review; changed answers that open new questions ask them first.
- Progress indicator: step count true on every path, or no total shown.
- Per step validation, specific messages, input kept on error.
- Timeout warning and resume behavior defined; one-time action protects against Back.
- Confirmation: reference, what happens next and when, contact, next links.
- A11y: focus target on step change and on error, step in title/heading, aria-current.
