---
title: "Workflow mockups research: fixing and improving workflows"
created: 2026-12-17
---

# 06 - Fixing and improving workflows

Scope: remedies for broken or weak multi-step workflows, measured case studies, and rules for iterating safely.
Legend: [F] = page fetched and read. [S] = seen only in search-result snippets. [U] = unverified or my own inference, no source.

## 1. Problem -> fix -> trade-off

| Problem | Fix | Trade-off / when not to | Source |
|---|---|---|---|
| Too many fields; fields nobody uses | Question protocol: list every item; keep it only if you can say why you need it, who must give it, how you check it, how you keep it secure | Stakeholders resist deletion; needs an owner per question | GOV.UK form structure [F] |
| One field confuses users and breaks a later step | Delete the field (Expedia "Company"); or hide it behind a link (Baymard: address line 2, coupon, company) | Hidden fields still need a path for the minority who need them | Baymard avg fields [F], Expedia [S] |
| Same data asked twice | Ask each piece of information once per journey; reuse it later | Needs shared state across steps (mockups must model it) | GOV.UK question pages [S] |
| Forced account / registration before task | Make it optional; offer "create account" at the confirmation step | Fewer accounts; harder repeat-customer tracking | Spool $300M button [F], Baymard [F] |
| Ineligible users find out late | Put eligibility / knock-out questions first | Short eligibility pages before the "real" form | GOV.UK form structure [F] |
| Users quit at the first heavy ask | Easy, low-commitment questions first; personal/contact details last (foot-in-the-door) | First step must be the right question; wrong first step = no gain | CXL, KlientBoost, Unbounce [S] (vendor data) |
| Users see questions that do not apply | Branching / skip logic so each user sees only relevant questions | Every branch is a path to design, review and test; branches in accordions confuse users | GOV.UK form structure [F], GOV.UK "no more accordions" [F] |
| Screen overload (10-15+ visible fields intimidate) | Split into steps or collapse optional fields: 20-60% fewer visible fields | More pages and clicks; split must follow task boundaries | Baymard form design [S] |
| Split into too many steps | Merge steps that users need together; NN/g hotel example: 1 screen overloaded, 5 too much navigation, 2 best | Only decide by testing | NN/g progressive disclosure [F] |
| Wizard but steps depend on each other (back-and-forth) | Do not use staged disclosure; put interdependent options on one screen | Denser screen | NN/g progressive disclosure [F] |
| Advanced options clutter the main path | Progressive disclosure, max 2 levels; clear label on the reveal control | 3+ levels "typically have low usability" | NN/g [F] |
| Progressive disclosure inside a wizard with branching | Avoid; Visa says it is redundant or confusing with branching | - | Visa design system [S] |
| Typing data the system can derive | Prefill / derive: city+state from ZIP (about 40% less typing), "billing same as shipping" default, reuse last answers | Always allow manual override of derived values | Baymard ZIP [S], Baymard avg fields [F], NN/g wizards [F] |
| Users split full name / misuse fields | One "Full name" field (42% typed full name into "first name") | Back-end may need split names | Baymard avg fields [F] |
| Errors found only at submit | Inline validation on blur (best variant: +22% success, -22% errors, -42% time) | Premature validation ("yelling at me") hurts; GOV.UK prefers validate on submit unless research shows need | ALA/Wroblewski [F], Baymard inline [F], GOV.UK validation [F] |
| Error persists after the fix | Clear the error live as soon as input is valid | - | Baymard inline [F] |
| Avoidable format errors | Accept many formats; strip spaces, hyphens, brackets | Server must normalise | GOV.UK validation [F] |
| Unhelpful error text | Say what went wrong and how to fix it; reuse the label's words; no "valid/invalid", no "please/sorry"; error summary at top + message at field; keep user input | - | GOV.UK validation [F], error-message adaptations [S] |
| Eligibility checked by validation error | Send user to a page explaining what to do next, not an error | Extra page | GOV.UK validation [F] |
| Users go back through every page before submit | "Check your answers" page with a Change link per answer; Continue returns to it | Long transactions: one check page per section | GOV.UK check answers [F], Carer's Allowance [S] |
| A change on review invalidates later answers | Ask the newly needed questions, then return to check answers; show only relevant sections | Stale answers on a dead branch: no official rule [U]: drop them and do not show them | GOV.UK check answers [F] |
| Long task, many sessions, info users must fetch | Save and return; "Save and continue" label only if you really save | Dev cost, secure storage, sign-in can put people off; confirm a user need | GDS data blog [F], GOV.UK button [S], NN/g wizards [F] |
| Long transaction with independent parts | Task list (complete multiple tasks) with status tags; any order where possible; tasks named by verb | Simplify first; only for longer, multi-session work. "Cannot start yet" rows not links | GOV.UK complete multiple tasks [F] |
| Task list used for a short, dependent flow | Linear wizard / one thing per page | Wizards slow repeat users; offer a fast path | NN/g wizards [F] |
| One huge form covers several jobs | Split into separate flows / tasks, one job each ("one wizard, one task") | Shared data must carry between flows | Microsoft wizard guidance [S] |
| Wizard without back, vague "Next" | Previous button; step list with current step; Next labelled with the next step's name | - | NN/g wizards [F] |
| Step needs info from elsewhere | Make each step self-sufficient; help text beside, not over, the form | - | NN/g wizards [F] |
| Async / other actor finishes the process | Confirmation page: reference number, what happens next and when, contact, save a record, link to tracking | GOV.UK says research is still needed for wider-task confirmation | GOV.UK confirmation pages [F] |
| Multi-actor hand-off (approver, reviewer) | Explicit status per item ("Cannot start yet", "In progress", "There is a problem"); user-decided completion for tasks someone else must check | [U] model each actor's view and each status as its own screen | GOV.UK complete multiple tasks [F] |
| Progress bar as a fix | Low value: removing it from Carer's Allowance made no difference to completion | Keep step count stable if you show one | GOV.UK "no more accordions" [F], one thing per page [F] |
| Required/optional unclear | Mark required (asterisk plus text) and/or optional; when only optional marked, 32% hit a required-field error | Asterisk not read by screen readers alone | NN/g via TPGi [S], W3C [S] |

## 2. Case studies (before -> after)

| Case | Change | Result | Source / status |
|---|---|---|---|
| "$300 million button" (Spool, unnamed retailer) | Register button -> Continue + "no account needed" message. Before: 45% of customers had multiple accounts; 160,000 password requests/day, 75% of those never bought | +45% purchasers; +$15M first month; +$300M first year | https://articles.centercentre.com/three_hund_million_button/ [F] |
| Expedia | Removed optional "Company" field; users typed bank name, then address check failed | about $12M profit/year | https://themarysue.com/expedia-12-million-field-delete , https://flowingdata.com/2010/11/05/simple-analysis-makes-expedia-extra-12m [S]; FlowingData returned 403; story from 2010, no recent confirmation |
| Inline validation study (Wroblewski + Etre, 2009) | 6 variants of a registration form, 22 users | Best inline variant vs submit-only: +22% success, -22% errors, +31% satisfaction, -42% time, -47% eye fixations. On-blur beat on-keypress; "before and while" worst | https://alistapart.com/article/inline-validation-in-web-forms/ [F]. Caveats: n=22, "indicative", within-subjects |
| Baymard checkout benchmark | - | Avg 11.3 fields / 5.1 steps (2024; 11.8 in 2021, 12.7 in 2019); most sites need 8; 17% abandoned over complexity | https://baymard.com/blog/checkout-flow-average-form-fields [F] |
| Baymard 16 -> 8 fields | Title only; guest checkout "as little as 6-8 fields"; 26% abandoned for long/complex checkout (older benchmark) | No measured outcome on page | https://baymard.com/research-articles/checkout-optimization-from-16-fields-to-8 [F] |
| Zuko / Beyond Clicks (property) | 30% dropped at one two-option question that often did not apply; field removed | Conversion 5.50% -> 9.95%; leads +81% | https://www.zuko.io/form-optimization-case-studies/beyond-clicks-property [F]; vendor, no control group stated |
| Zuko / Appalachian Underwriters | Form changes from analytics | Completions +20%; time 10.5 -> 8.5 min | zuko.io case study [S] |
| GOV.UK A/B tests (2017) | Child maintenance: removed distracting link (62% completion via link vs 85% via main button) | Main-button clicks +6% | https://insidegovuk.blog.gov.uk/2017/11/14/using-ab-testing-to-measurably-improve-common-user-journeys/ [F] |
| GOV.UK DVLA contact page | Button "Start now" -> "find contact details" | +30% clicks mobile, +14% desktop; est. 780,000 more correct sessions/year | same [F] |
| Carer's Allowance | Removed progress indicator | No change in completion | https://userresearch.blog.gov.uk/2015/08/13/no-more-accordions-how-to-choose-a-form-structure/ [F] |
| Carer's Allowance | Added Check Your Answers after data showed users went back through pages | Reduced completion time (no number) | dwpdigital.blog.gov.uk 2016 [S] |
| GOV.UK one thing per page | Adopted across services | No quantitative data published; claimed easier for low-confidence users, mobile, errors, branches, saving | https://designnotes.blog.gov.uk/2015/07/03/one-thing-per-page/ [F] |
| Foot-in-the-door multi-step (vendors) | Split form, easy first step | KlientBoost +214% (2 steps); Convertica +51.6%; Reform +13% leads | cxl.com, klientboost.com, convertica.org, reform.app [S]; vendor claims, low trust |

## 3. Rules for iterating safely

- Diagnose before fixing: find the drop-off field/step (field-level analytics, loops between pages, long time on page, errors per page, phone calls from people who gave up). GDS data blog [F], Zuko [F].
- One hypothesis, one change, then measure (Beyond Clicks: one field, one test; GOV.UK: A/B per change, drop losers fast). [F]
- A/B testing is not a silver bullet; pair it with user research (research makes hypotheses, tests confirm). GOV.UK A/B post [F].
- Start from the simplest structure (one thing per page), merge only on evidence; never merge to hide too many questions. GOV.UK [F].
- Find the right step count by testing, not by rule (NN/g 1 vs 2 vs 5 screens). [F]
- Simplify before adding structure: try to remove tasks before adding a task list; question protocol before layout work. GOV.UK [F].
- Map every path as a state graph; cover valid transitions and invalid ones (e.g. skipping a mandatory step); keep a data matrix per path (happy, invalid, boundary). momentic.ai [S] (vendor).
- Test under different roles/permissions and data. UXPin [S].
- Prioritise regression checks by user impact and business risk. appcues [S].
- [U] Regression guard for mockups: before a fix, list all paths (branch combos x actors x states); after the fix, re-walk every path, not only the fixed one. Specifically re-check: data asked once still flows to every later screen; check-answers page still lists every answer for every branch; Change links return correctly; a branch change does not leave orphan answers; step counts and labels still match.
- [U] Keep a per-question "where used" map (question protocol) so removing or moving a question shows which later steps break.
- Keep human review for UX judgment; scripted checks miss it. quashbugs [S].

## Gaps
- No GOV.UK before/after completion number for a full form redesign found.
- No official rule for answers made stale by a branch change (only "ask new questions, then return").
- Multi-actor / async guidance is thin; confirmation-page and task-list status rules are the nearest.
- NN/g smart-defaults article not found; defaults sourced from Baymard and NN/g wizards.
