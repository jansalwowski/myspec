---
title: "Workflow mockups research: diagnosing invalid workflows"
created: 2026-12-17
---

# 05: Diagnosing an invalid or poorly performing workflow

Scope: (a) design time (mockup set, flow diagram), (b) run time (live flow), (c) severity.
Markers: [V] = seen on the cited page. [S] = from a search-result summary only, page not opened. [D] = derived by me (graph reasoning), no source.

## 1. Core rule: "where" first, then "why"

- Quantitative data (funnel, analytics) shows WHERE a flow fails. It does not show WHY. NN/g: "a lack of context and meaning is a big limitation of quantitative methods like analyzing analytics data." [V] https://www.nngroup.com/articles/triangulation-better-research-results-using-multiple-ux-methods/
- Triangulate: confirm a symptom with a second, independent source (logs + support tickets + observation). "use multiple research methods, so the limitations of one method are mitigated by data from another source." [V] same URL
- Explanatory sequential design: quantitative first, then qualitative to explain. [S] https://www.nngroup.com/articles/mixed-methods-research/
- GOV.UK: "Do not just rely on digital analytics. Use a range of data sources" (user feedback, call-centre data). [V] https://www.gov.uk/service-manual/measuring-success/measuring-the-success-of-your-service
- GOV.UK analysis should answer: what happened, why, what to do. Add context with segments, trends over time, comparison with similar services. [S] https://www.gov.uk/service-manual/measuring-success
- Issues flagged by two sources (journey map + analytics drop-off) get top priority. [S] vendor blog (musemind), low authority.
- For a review skill: each finding should state symptom, suspected cause, evidence, and what would confirm it. One signal alone = hypothesis, not diagnosis. [D]

## 2. Design-time diagnosis (mockup set / flow graph)

Treat the workflow as a directed graph: screens = nodes, actions = edges, plus a data ledger (field -> collected where, used where) and a state list per screen. Most holes become mechanical checks. [D]

### 2.1 Structural checks [D unless cited]

| Check | Rule |
|---|---|
| Orphan screen | Every screen except the entry has >= 1 incoming edge. "Orphan screens: defined but never navigated to." [S] flow-audit playbooks (github aditya305/mobile-ux-audit, skills.sh patterns-flow-mapping) |
| Dead end | Every screen except terminal ones has >= 1 outgoing edge; terminal screens say what happens next. "Dead ends: screens with no exit points." [S] same |
| Back edge | Every question page has a back link; back returns to the prior page in its last state; one-time actions (payment) show a message, do not repeat. [V] https://design-system.service.gov.uk/patterns/question-pages/ |
| Reachability | Every terminal state (success, rejected, saved-for-later, cancelled) is reachable from entry. |
| Branch merge | Each branch either rejoins the main path or ends in a named terminal state. A branch that ends nowhere is a hole. |
| Edit loop | From the review/check-answers page, each "Change" link goes to the right step and returns to review, not to the start of the flow. |
| Check answers | Review page before final submit; for large multi-section flows, one per section. [S] https://design-system.service.gov.uk/patterns/check-answers , https://service-manual.nhs.uk/design-system/patterns/check-answers |
| Exit / resume | Cancel, save-and-exit, timeout, and resume entry points exist where the flow is long. |

### 2.2 Data checks [D unless cited]

| Check | Rule |
|---|---|
| Used but never collected | Every value shown or used in a condition (summary, branch rule, confirmation) is collected on an earlier step on every path that reaches it. |
| Collected but never used | Every field has a consumer (later step, submit payload, spec requirement). "Only ask for information you really need"; make clear "why you're asking each question." [V] question-pages URL |
| Asked twice | "do not ask a user to re-enter information they've already provided." Pre-fill instead. [V] question-pages URL |
| Path-dependent data | A field skipped on branch A but required on a later shared step = hole. Check each path separately. |
| Eligibility late | Knock-out questions come first; users who fail eligibility should not count as started. [S] https://www.gov.uk/service-manual/measurement/completion-rate , https://design-system.service.gov.uk/patterns/check-a-service-is-suitable |

### 2.3 State checks

- Every async step has loading, empty, error, success states drawn. Missing empty/loading/error states and dismiss traps are listed as critical in an iOS flow-audit skill. [S] https://charleswiltgen.github.io/Axiom/skills/ui-design/ux-flow-audit
- Every validation rule has an error message placed next to its field and a fix path. Inline validation; remove the error once fixed; do not validate too early. [S] https://baymard.com/blog/inline-form-validation
- Users may still submit with inline errors shown, so a submit-time error summary is still needed. [S] same
- Server-side failures (submit fails, session expired, duplicate) have UI. [D]
- Heuristic lens per state: Visibility of system status; User control and freedom; Error prevention; Help users recognize, diagnose, recover from errors. [V] https://www.nngroup.com/articles/ten-usability-heuristics/

### 2.4 Spec vs flow

- Trace every acceptance criterion to at least one screen + edge; trace every screen back to a requirement (screens with no requirement = scope creep). [D]
- Every spec'd role / actor / permission variant has its path. [D]
- Count of terminal states in spec = count in flow. [D]

### 2.5 Walkthrough methods (human or agent role-play)

- Cognitive walkthrough (NN/g): step through the task flow; at each step ask [V] https://www.nngroup.com/articles/cognitive-walkthroughs/
  1. "Will users try to achieve the right result?"
  2. "Will users notice that the correct action is available?"
  3. "Will users associate the correct action with the result they're trying to achieve?"
  4. "After the action is performed, will users see that progress is made toward the goal?"
  - Any No = the step Fails. Define steps and variants before the session. [S] https://www.nngroup.com/articles/cognitive-walkthrough-workshop/
- Heuristic evaluation with the 10 heuristics, per screen AND per transition. [V] ten-usability-heuristics URL
- Journey map (NN/g): actor, scenario + expectations, phases, actions/mindsets/emotions, opportunities. Gaps = phases with unanswered user questions, emotion-line dips, places where problems cluster in support tickets. Separate evidence from assumptions. [V] https://www.nngroup.com/articles/journey-mapping-101/
- Assumption maps should show gaps on purpose, to be filled by research. [S] https://www.nngroup.com/articles/journey-mapping-approaches/
- Service blueprint adds the back-stage (people, props, processes) behind each touchpoint: finds operational gaps (e.g. a "we will email you" step with no sender). [S] https://nngroup.com/articles/service-blueprints-definition/
- Agent-friendly adaptation [D]: walk each persona x each path (happy, each branch, each error, back, edit-from-review, resume) and log at which step a question fails.

## 3. Run-time diagnosis (live flow)

### 3.1 Funnel and completion

- Completion rate = % of started transactions that finish. Exclude eligibility drop-outs from "started". Split journeys need cohort analysis. [S] https://www.gov.uk/service-manual/measurement/completion-rate
- Funnel per step shows where users drop off; GDS example for legalising documents. [S] https://gds.blog.gov.uk/2013/09/09/comparing-transactions-step-by-step
- Funnel analysis needs event tracking on each step; without it, fall back to heuristic review and add events. [S] netguru UX-audit guide (vendor)
- Usability benchmarking: task completion rate + time per task, repeated over time. [V] gov.uk measuring-the-success URL

### 3.2 Field-level form analytics (Zuko) [V] https://www.zuko.io/blog/form-analysis-basic-principles

| Metric | Points to |
|---|---|
| Low starter rate | daunting form, unclear benefit, confusing instructions, tech fault, wrong audience |
| Falling starter-to-completion | friction inside the form |
| Abandon per field (count and %) | the field where people leave |
| Error messages shown, per message | fields where users cannot enter valid data |
| Field returns | errors or second-guessing; "the more field returns, the more frustrations" |
| Time per field | hesitation / confusion, esp. vs internal testing |
| Short time before abandon | confusing form or wrong audience; similar time to completers = form itself causes drop |
| Unexpected field order (field flow) | confusion |

- Principles: real behaviour data, trends before fields, benchmark against own past, segment (completed vs abandoned, traffic source). [V] same
- Field returns = mean times a starter went back to a field already left. [S] https://www.zuko.io/guides/metric-definitions

### 3.3 Frustration signals (session replay)

- Rage click: rapid repeated clicks in one area; the UI "didn't react the way your customer wanted". Next/Previous buttons can trigger it by design. [V] https://help.fullstory.com/hc/en-us/articles/360020624154
- Dead click: nothing changes within a few seconds (non-working button, text that looks like a link). [V] same
- Error click: click right before a JS/console error = likely bug. [V] same
- Thrashed cursor: confused, lost, hesitating, or waiting for load. [V] same
- Thresholds differ by vendor (Datadog: >3 clicks / 1 s window); mouse only, not keyboard. [S] https://docs.datadoghq.com/real_user_monitoring/browser/frustration_signals/
- Method: filter sessions by signal, group by element, watch replay at that moment. [S] https://amplitude.com/docs/session-replay/analyze-frustration

### 3.4 Other sources

- Support tickets / call-centre data, grouped by step: shows where problems concentrate and gives the user's own words. [V] journey-mapping-101, triangulation URL, gov.uk measuring URL
- Abandonment surveys. Baymard checkout reasons (US): extra costs 40% [S], distrust with card 19%, forced account 18%, too long/complicated 17%, errors/crashes 17%, cost not visible up front 12%, card declined 10%. [S] https://baymard.com/blog/cart-abandonment-rate . Use as a prior list of causes, not as truth for other domains.
- HEART (Rodden, Hutchinson, Fu, Google 2010): Happiness, Engagement, Adoption, Retention, Task success; Goals -> Signals -> Metrics; pick <= 3 goals; not every category fits every product. For workflows, Task success (completion, time, error rate) is the main lens. [S] https://research.google.com/pubs/archive/36299.pdf (PDF fetched but not readable; content from search summaries)

## 4. Symptom -> likely causes -> how to confirm

| Symptom | Likely causes | How to confirm |
|---|---|---|
| High drop-off at step N | (1) unexpected / sensitive question (2) user lacks a document or info (3) confusing error / validation (4) slow load or tech failure (5) surprise cost or commitment (6) eligibility learned late (7) wrong audience | Field-level abandon on step N (which field?); time-before-abandon vs completers; error-message counts; page load / API error logs for step N; replay of abandoned sessions; support tickets naming step N; segment by device / source |
| Abandon on one field, long time on it | unclear label, info not at hand, privacy concern | time per field, field returns, replay; walkthrough Q1/Q3 on that field |
| Many field returns | strict or unclear format, error shown late, second-guessing | error-message counts per field, replay; check validation rules vs mockup |
| Same error repeated by one user | message does not say how to fix; rule not stated up front | error counts per session; read the message vs heuristic 9 |
| Short sessions then exit (bounce at start) | form looks long, value unclear, wrong audience | starter rate by traffic source; first-screen review |
| Rage clicks on Continue | button disabled without reason, slow submit with no loading state, silent validation | replay; network timings; check mockup has loading + disabled-reason states |
| Dead clicks | element looks clickable, broken control | group dead clicks by element; replay |
| Error clicks | JS bug on that action | console/error logs at that timestamp |
| Users loop back to an earlier step | needed info only shown earlier; review page edit loop broken | navigation path analysis; check edit-return edges |
| Completion falls over time with no change | traffic mix changed, external dependency slower | segment by source / time; compare with release log [S] services.blog.gov.uk 2021 |
| Support tickets about "where is my X" after submit | terminal state unclear, no confirmation / next steps, back-stage gap | ticket grouping; service blueprint of post-submit |
| Data wrong or missing in back office | field collected on one branch only; used-but-not-collected | data ledger per path (2.2) |
| Design-time: orphan screen | missing entry edge, leftover screen, scope creep | graph check; trace to requirement |
| Design-time: dead end | missing next action / terminal message | graph check |
| Design-time: summary shows value never asked | used-but-not-collected on some path | data ledger per path |
| Design-time: branch never rejoins | missing merge or missing terminal state | graph reachability |
| Design-time: state with no UI | loading / error / empty / timeout not drawn | state checklist per async step |
| Design-time: flow differs from spec | spec changed, mockups built screen by screen | AC -> screen trace both ways |

## 5. Severity model

### 5.1 Nielsen scale [V] https://www.nngroup.com/articles/how-to-rate-the-severity-of-usability-problems/

- 0: not a usability problem
- 1: cosmetic; fix only if time allows
- 2: minor; low priority
- 3: major; high priority
- 4: usability catastrophe; "imperative to fix this before product can be released"
- Factors: frequency (common/rare), impact (easy/hard to overcome), persistence (one-time or repeats), market impact.
- One evaluator's rating is "too unreliable"; mean of 3 evaluators is enough for most uses. (For an agent: several independent reviewer passes, or explicit rules.) [V]

### 5.2 Proposed workflow mapping [D]

| Level | Workflow meaning | Examples |
|---|---|---|
| 4 Blocker | user cannot finish, or the outcome is wrong / data lost | dead end, unreachable success state, used-but-not-collected on a reachable path, back loses entered data, no UI for submit failure, double charge on back |
| 3 Major | user can finish only with outside help or many retries; affects many users | unclear error with no fix path, eligibility asked last, edit-from-review restarts flow, no loading state on slow submit |
| 2 Minor | slows or confuses, user recovers alone | asked twice, unclear label, missing progress indicator |
| 1 Cosmetic | wording, spacing, consistency | inconsistent button labels |
| 0 | not a problem | reviewer disagreement resolved |

- Raise one level when the problem is on the happy path (high frequency) or repeats on every visit (persistence). Lower one level when only on a rare branch with an easy workaround. The scale stops at 4, and a problem where the user cannot finish or loses data stays at 4 however rare the path. [D, based on Nielsen factors]
- Release gate: any level 4 blocks; several level 3 should block. ("it will probably be unadvisable to release it" with several disastrous problems.) [V paraphrase, Nielsen URL]

## 6. Notes for the skill [D]

- Design-time checks in 2.1 to 2.4 are mostly mechanical once the skill keeps a flow graph + data ledger + state list. Make the review step compute them, not eyeball them.
- Output each finding as: symptom, location (screen/edge/field), suspected cause, evidence, severity 0-4, confirm-by.
- Mark run-time methods (section 3) as "instrumentation to add" in the spec, so the live flow can be diagnosed later (step events, field events, error-message events).

## Unverified / gaps

- HEART PDF not readable; HEART claims from search summaries.
- NN/g "UX audit" article URL guessed (ux-audits-why-how) returned 404; no NN/g audit page used.
- Fullstory blog "top rage clicks" page had no relevant body; used Fullstory help article instead.
- Baymard "adaptive error messages" article not opened.
- Flow-audit definitions (orphan, dead end) come from community skill/playbook pages, not from an authority.
