---
title: "Workflow mockups research: building multi-step workflows"
created: 2026-12-17
---

# 01 – Building multi-step workflows: rules, concepts, checklists

Scope: how to model a workflow before drawing screens, how to split it into steps, and how to model state.
Legend: [opened] = page fetched and read. [search] = seen only in search results. [unverified] = claim not confirmed in a primary source.

## 1. Rules (numbered, each with rationale and source)

### Model before screens
1. **Start from the user goal, then break it into tasks and subtasks (hierarchical task analysis).** A goal ("register") is not a task ("fill a form"). Each level gets a "plan": step order, and which steps apply to whom or when. Why: steps and branches come out of the plan, not out of single screens. https://www.nngroup.com/articles/task-analysis/ [opened]
2. **Write a question protocol before you design any page.** List every piece of data. Keep a question only if you know why you need it, what you will do with it, who must answer it, how you will check it, and how you will keep it current. Why: removes fields nobody uses and shows which data each later step depends on. https://www.gov.uk/service-manual/design/form-structure [opened]; Jarrett: https://www.effortmark.co.uk/tag/question-protocol/ [search]
3. **Draw the flow (flowchart) for every path and decision, and a wireflow for screen-level interaction.** Flowcharts "exhaustively document complex workflows". Wireflows show the screen, the hotspot that leads on, and the result state. Why: one view for completeness, one for context. https://www.nngroup.com/articles/wireflows/ [opened]; flow vs journey: https://www.nngroup.com/articles/user-journeys-vs-user-flows/ [opened]
4. **Model the flow as a state machine: finite states + events + transitions + one initial state + final state(s).** "Each combination of state and event always points to the same next state." Why: a finite list of states makes impossible states and bad transitions visible. https://stately.ai/docs/state-machines-and-statecharts [opened]
5. **Put branching in guarded transitions, with a default (fallback) transition last.** Guards are pure true/false checks on context + event; first guard that passes wins; unguarded last transition catches the rest. Why: every branch point has a defined outcome, so no dead ends. https://stately.ai/docs/guards [opened]
6. **Keep collected data in one context object, separate from the step (finite state); update it only on transitions.** "context is how you store data in a state machine"; it is immutable, changed with assign. Why: data passed between steps is explicit; each step reads from and writes to one place. https://stately.ai/docs/context [opened]
7. **Use hierarchy (sections with sub-steps) and parallel regions for independent parts.** Harel statecharts add hierarchy, concurrency and communication to flat state diagrams. Why: large flows stay readable; independent tasks (task list) map to parallel regions. https://stately.ai/docs/state-machines-and-statecharts [opened]; Harel 1987 paper: https://www.inf.ed.ac.uk/teaching/courses/seoc/2006_2007/resources/statecharts.pdf [search]

### Splitting and ordering steps
8. **Start with one thing per page** (one question, one decision, or one piece of information). Merge pages only when research shows it helps. Why: focus, easier errors and recovery, save-as-you-go, easier branching. https://www.gov.uk/service-manual/design/form-structure [opened]; https://design-system.service.gov.uk/patterns/question-pages/ [opened]
9. **One "thing" may need several fields** (date of birth = 3 fields; one page can answer one question with many fields). Why: the unit is the question, not the input. https://www.gov.uk/service-manual/design/form-structure [opened]; https://smashingmagazine.com/2017/05/better-form-design-one-thing-per-page [opened]
10. **Put eligibility questions first; design for the most common user group first.** Why: ineligible users stop early and do not waste time. https://www.gov.uk/service-manual/design/form-structure [opened]
11. **Group steps by topic (shipping, payment); make optional steps easy to spot and skip.** https://www.w3.org/WAI/tutorials/forms/multi-page/ [opened]
12. **Use branching so users see only questions that apply to them; let the server/flow decide the next page from the answer.** Why: avoids show/hide panels that break when answers change. https://www.gov.uk/service-manual/design/form-structure [opened]; https://smashingmagazine.com/2017/05/better-form-design-one-thing-per-page [opened]
13. **Count fields, not only steps.** Baymard: field count affects checkout UX more than step count; average 11.3 fields vs ~8 needed; usability suffers at 8+ steps. Defer optional data (account creation to confirmation, billing = shipping by default). https://baymard.com/blog/checkout-flow-average-form-fields [opened]
14. **Never ask for data the user already gave.** Reuse and pre-fill. https://design-system.service.gov.uk/patterns/question-pages/ [opened]
15. **Wizard = fixed order; if users benefit from any order, use a task list instead.** NN/g: enforce sequential order in wizards; any-order need means "not suited to be provided as a wizard". GOV.UK task list: "allow users to complete tasks in any order" where possible; "Cannot start yet" when a task depends on another. https://www.nngroup.com/articles/wizards/ [opened]; https://design-system.service.gov.uk/patterns/complete-multiple-tasks/ [opened]
16. **Make each step self-sufficient.** Users must not need to look up data elsewhere in the app to finish a step. https://www.nngroup.com/articles/wizards/ [opened]

### Navigation, state and ending
17. **Every step has Back, and Back returns the previous page in the state the user last saw it; browser Back must work.** After one-time actions (payment), Back shows a sensible message, not a repeat. https://design-system.service.gov.uk/patterns/question-pages/ [opened]
18. **Save data as the user goes; allow exit midway and resume.** Keep current-step data when moving to another step. https://www.w3.org/WAI/tutorials/forms/multi-page/ [opened]; https://www.nngroup.com/articles/wizards/ [opened]
19. **End with "Check your answers" before submit; each Change link opens the pre-filled step and returns to the check page.** If a change triggers new branch questions, ask them first, then return. Show only relevant sections; skipped optional = "Not provided". https://design-system.service.gov.uk/patterns/check-answers/ [opened]
20. **End with a confirmation page: reference number (if any), what happens next and when, contact, way to save a record.** https://design-system.service.gov.uk/patterns/confirmation-pages/ [opened]
21. **Show progress: total steps at start, current step on every step, step number first in the page title; use a non-count indicator when step count depends on answers.** https://www.w3.org/WAI/tutorials/forms/multi-page/ [opened]; NN/g: list of steps with current highlighted, short labels https://www.nngroup.com/articles/wizards/ [opened]
22. **Unique, specific heading per step; "Continue" (not "Next") button.** NN/g adds: action-named buttons beat generic "Next/Previous". https://design-system.service.gov.uk/patterns/question-pages/ [opened]; https://www.nngroup.com/articles/wizards/ [opened]

## 2. Key concepts and vocabulary

- **Goal vs task**: goal = outcome ("get registered"); task = observable activity with start and end. (NN/g task analysis)
- **Hierarchical task analysis (HTA)**: goal → operations → subtasks; a **plan** at each level gives order and conditions.
- **User journey vs user flow**: journey = cross-channel, long, includes emotions; flow = steps + system responses in one product, short. (NN/g)
- **Flowchart / wireflow / task diagram**: exhaustive paths / screens + hotspots + result states / task structure. (NN/g)
- **Question protocol**: table of every question, who uses the answer, why, how checked. (GOV.UK, Jarrett)
- **One thing per page (OTPP)**: one question, decision or piece of info per screen; "start with" it. (GOV.UK, Adam Silver)
- **Question page / Check answers page / Confirmation page / Start page / Task list ("Complete multiple tasks")**: GOV.UK pattern names.
- **Task statuses**: Completed, Incomplete (minimal); Not yet started, In progress, Cannot start yet, There is a problem. (GOV.UK)
- **Wizard**: fixed-order step sequence for novice or infrequent tasks; poor for interruption and comparing across steps. (NN/g)
- **State machine terms**: state, event, transition, initial state, final state, guard, default transition, context, assign, hierarchical (parent/child) state, parallel state/region. (Stately/XState)
- **Statechart**: Harel 1987; state diagram + hierarchy + concurrency + communication.
- **Happy path / alternate path / branch / dead end / impossible state**: working vocabulary [general usage, not from one source].
- **Entry points / exit points**: no primary source above defines them for flows; NN/g flow article does not mention them [unverified as a sourced term].

## 3. Checklists found

**Question protocol per field (GOV.UK form structure)** – for each question:
- [ ] Why do we need it? [ ] What do we do with it? [ ] Who must answer it? [ ] How do we check it? [ ] How do we keep it current and secure?

**Form structure process (GOV.UK)**: list all data needed (protocol) → eligibility first → common user group first → one thing per page → branching for relevance → consistent question/statement headings.

**Question page (GOV.UK)**: [ ] Back link at top [ ] one question [ ] unique heading tied to the question [ ] label/legend as heading [ ] "Continue" button, left-aligned [ ] section shown as caption, not heading [ ] no re-asking known data.

**Check answers (GOV.UK)**: [ ] placed right before confirmation (or end of each section for big flows) [ ] Change link per answer with hidden text [ ] Change opens pre-filled [ ] Continue returns to check page [ ] new branch questions asked before return [ ] only relevant sections [ ] skipped optional = "Not provided".

**Confirmation (GOV.UK)**: [ ] reference number if any [ ] what happens next and when [ ] contact details [ ] next-step links [ ] feedback link [ ] save a record (PDF) [ ] bookmarked URL handled.

**Task list (GOV.UK)**: [ ] only for long, multi-session flows [ ] shown at start and on return [ ] tasks start with a verb [ ] minimal statuses [ ] "Cannot start yet" grey + unlinked for dependencies [ ] "Have you completed this section?" radio at task end [ ] user can always re-enter a task.

**Wizard (NN/g)**: [ ] novice/infrequent task [ ] steps list with current highlighted, short labels [ ] enforced order [ ] Next + Previous with action labels [ ] steps self-sufficient [ ] help beside, not over [ ] save and exit midway [ ] reuse past choices as defaults.

**Multi-page accessibility (W3C WAI)**: [ ] instructions repeated per page [ ] logical grouping [ ] optional steps skippable [ ] no time limit, or adjustable [ ] step number first in `<title>` [ ] total steps told at start [ ] progress on every step (ordered list, hidden "completed/current" text) [ ] links to completed steps [ ] current-step data saved on navigation.

**Checkout field reduction (Baymard)**: one full-name field; hide Address line 2; hide coupon; billing = shipping by default; delay account creation to confirmation; hide optional fields; address lookup.

**State model completeness (derived from Stately docs; my synthesis)**: [ ] one initial state [ ] every non-final state has an outgoing transition for each expected event [ ] every guarded event has a default transition [ ] every state reachable from initial [ ] at least one final state reachable from every state [ ] all data in context, updated only via transitions.

## Notes on gaps
- Luke Wroblewski: only search results seen. His MIX10 slides (https://static.lukew.com/MIX10_WebForms_Lukew_03152010.pdf [search]) report inline multi-step (accordion) forms tested fast with no conversion loss [unverified]. Forms as a "conversation" (https://rosenfeldmedia.com/luke-wroblewski-on-the-most-common-web-form-mistake/ [search]).
- Adam Silver "End with one thing per page" (2025): https://adam-silver-2.kit.com/posts/end-with-one-thing-per-page [search]; says OTPP rarely fails in testing [unverified].
- Just Eat "2 million orders/year" after splitting checkout is an estimate from a conversion lift (Smashing article) [opened].
