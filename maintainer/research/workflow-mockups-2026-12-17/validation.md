---
title: "Workflow mockups research: validating a workflow before it is built"
created: 2026-12-17
---

# 04 – Validating a workflow design before it is built

Scope: how to check a multi-screen workflow (wizard, multi-stage form) for holes, with a method an AI agent can run on a static mockup set.
Legend: **[seen]** = I read the page or snippet. **[unverified]** = from memory or a secondary source only.

## Key idea

- Mockups made one at a time are disconnected pictures. To check a workflow you need a **model**: a list of screens (states), the actions between them (transitions, each with a guard), and the data each screen reads and writes.
- With that model, most structural holes become graph checks. Run them first because they are cheap. Then walk the paths as a persona, and use human methods last.
- So the new skill should write a machine-readable flow manifest (for example `flow.yml` or JSON). The agent validates the manifest and then checks that the mockups match it.

## A. Formal and structural checks (state machine or graph)

### A1. Harel statecharts, SCXML, XState
- Statecharts extend flat state diagrams with hierarchy (nested states), orthogonality (parallel regions) and history (re-enter the last sub-state). Source: Harel 1987 [seen, search snippet] https://www.inf.ed.ac.uk/teaching/courses/seoc/2006_2007/resources/statecharts.pdf
- How this maps to flows:
  - Hierarchy means a step contains sub-states: editing, validating, error, saving.
  - A history state means "resume where I left off" or "Back returns to the last sub-step".
  - Parallel regions cover independent sections, such as a checklist-style form.
- SCXML (W3C Rec, 2015) [seen] https://www.w3.org/TR/scxml/
  - Each transition has `event`, `cond` (guard) and `target`. If several match, the first in document order wins.
  - Hazard: an event with no matching transition is **silently discarded**. In a UI this is a "dead button".
  - An atomic state with no outgoing transition stays active forever. That is a sink.
  - A compound state with no `<final>` child never emits `done`. That is a step that can never finish.
  - `error.execution` is an explicit error event. The rule follows from this: every async action needs an error transition.
  - Deep and shallow `<history>` model resume.
- What it catches: undefined or unhandled events, sinks, missing error transitions, unclear resume behaviour.
- Cost: low once the model exists. Agent-runnable: **yes**, on the manifest.

### A2. Graph checks and path generation (XState graph / model-based testing)
- `getShortestPaths` gives one shortest path to each reachable state. That is **state coverage only**: some transitions never appear. [seen] https://stately.ai/docs/xstate-graph
- `getSimplePaths` gives all non-cyclic paths from the start. The docs say it gives "complete transition coverage". [seen, same page] Caution: a simple path never visits a screen twice, so it cannot take a Back edge or a loop edge (retry after an error). For flows with Back or loops, build the path set per transition instead: for each edge, the shortest path to its source plus that edge.
- Context can make the state space infinite. Bound it with `stopWhen` or `limit`. [seen]
- Legacy `@xstate/test`: attach `meta.test` assertions per state, map events to real actions, generate plans, run them against the system under test (SUT). `testCoverage()` checks **state** coverage, not transition coverage. [seen] https://stately.ai/docs/xstate-test
- API generations differ: v4 `createModel`, v5 `xstate/graph`, v6 `@xstate/test` `testPaths`. Check the version before you copy code. [seen, search snippet]
- What it catches: unreachable screens, screens you cannot leave, untested transitions.
- Cost: low. Agent-runnable: **yes**. An agent can run BFS/DFS over a YAML graph with no library at all.

### A3. Petri nets and workflow-net soundness (van der Aalst)
- Workflow net (WF-net): one source place (start), one sink place (end), and every node lies on a path from the source to the sink. [seen] https://en.wikipedia.org/wiki/Petri_net
- **Soundness**, 3 conditions [seen, search snippets of van der Aalst papers]:
  1. **Option to complete:** from every reachable state, the end can still be reached. There is no deadlock and no livelock.
  2. **Proper completion:** at the end, nothing else is still "running". There are no orphan parallel branches or half-finished sub-tasks.
  3. **No dead transitions:** every task can run on some path.
- Variants (relaxed, weak, lazy soundness): 8 notions, all decidable. Source: "Soundness of Workflow Nets: Classification, Decidability, and Analysis" (2011). [seen as a search snippet; details unverified] The van der Aalst PDF https://www.vdaalst.com/publications/p628.pdf was not readable through fetch.
- Petri net liveness: L0 = a dead transition, L4 = it can always fire again. Bounded means a finite reachability graph. [seen, Wikipedia]
- Mapping to UI flows:
  - Deadlock means a screen where every action is disabled or missing.
  - Livelock means a loop with no exit, for example validation that always sends the user back.
  - A dead transition means a button or branch that no input can reach.
  - Improper completion means "Submitted" while a parallel sub-flow (upload, payment) is still pending.
- Tooling: a 2024 BPMN soundness checker shows violations in the model with **counterexample paths** and **proposes fixes**, with checks under 500 ms. [seen, abstract] https://arxiv.org/abs/2407.03965. This is the model to copy: report each defect with its path, plus a suggested fix.
- Cost: low for linear or branching flows. Complexity grows only with real concurrency. Agent-runnable: **yes**. Simple wizards are plain directed graphs, so reachability plus "can reach end" is enough.

## B. Data-flow checks
- Data-flow anti-patterns for workflow nets with data (WFD-nets), from Trčka, van der Aalst and Sidorova (CAiSE 2009), written as temporal-logic formulas and checked by model checking. [seen, search snippet] https://research.tue.nl/en/publications/data-flow-anti-patterns-discovering-data-flow-errors-in-workflows/
  - **Missing data:** a field is read but never written on some path. It was skipped by a branch, or it was deleted and not re-created. [seen]
  - **Redundant data:** a field is written but never read. [seen as a named error; exact definition unverified]
  - **Lost data:** a value is overwritten before it is read. [named in a 2023 follow-up; definition unverified]
  - **Inconsistent data:** parallel branches write the same field. [named; definition unverified]
- NN/g wizard guidance [seen] https://www.nngroup.com/articles/wizards/:
  - Each step should be self-sufficient, not dependent on information from another screen.
  - Reuse data the app already has; do not ask for it again.
  - Hide steps that do not apply.
- Mechanical form: write a produces/consumes table per screen, then check every path:
  - Every consumed field is produced earlier on **that** path.
  - No field is collected twice.
  - Every produced field is used somewhere: a later screen, the summary, or the submit payload.
- Cost: low. Agent-runnable: **yes**, if the manifest lists fields per screen.

## C. Path and scenario coverage (persona walk)
- Enumerate paths from A2: the happy path, each branch, and each error path, plus one path per Back or loop edge (simple paths cannot contain those).
- Add the **non-forward** events to every step: Back, Cancel or Close, reload or resume, session timeout, server error, validation error, double submit.
- For each path, walk it as a named persona with concrete data. At each screen, check that the screen shows what this persona needs: data from earlier steps, a correct progress indicator, and labels.
- Coverage targets, from cheapest to strongest:
  - Every screen is visited (state coverage).
  - Every transition is taken (transition coverage: one path per edge, which may repeat screens, because simple paths miss Back and loop edges).
  - Every guard value is tried (branch coverage).
  - Every field is checked from where it is produced to where it is consumed (data coverage).
- Cost: medium. Agent-runnable: **yes**, but the persona judgement is heuristic. Output is a per-path trace table.

## D. Human (inspection and test) methods
| Method | Catches | Cost | Agent on static mockups? |
|---|---|---|---|
| Cognitive walkthrough: 4 questions per step. 1) Will users try to achieve the right result? 2) Will they notice the correct action is available? 3) Will they associate the action with the result? 4) After the action, will they see progress toward the goal? Any "no" = the step fails. [seen] https://www.nngroup.com/articles/cognitive-walkthroughs/ https://en.wikipedia.org/wiki/Cognitive_walkthrough | Learnability problems for new users. Hidden or misleading controls. Missing feedback after an action. | Low: no users needed. Best for complex or new flows; too much for a standard checkout. [seen] | **Yes, partly.** It needs a task plus the correct action sequence. Weakness: it is judgement, not observation. Wikipedia warns that evaluators must follow the correct sequence, not wander. |
| Heuristic evaluation with Nielsen's 10 heuristics, applied per transition. Most relevant to flows: #1 visibility of system status (progress, saving), #3 user control and freedom (Back, Cancel, undo), #5 error prevention (confirm before destructive or final submit), #6 recognition rather than recall (show earlier answers), #9 recover from errors. [seen] https://www.nngroup.com/articles/ten-usability-heuristics/ | Missing exits, missing status, recall burden, poor error recovery. | Low | **Yes.** Turn each heuristic into per-screen checklist questions. |
| Task analysis (HTA): split the goal into tasks and subtasks, with "plans" for conditional steps. [seen] https://www.nngroup.com/articles/task-analysis/ | Too many steps, repeated steps, high mental load at decision points, conditional steps that are hard to find. The user's goal versus a screen-by-screen view. | Medium. Needs observation for real input. | **Partly.** An agent can derive an HTA from the spec and compare it to the screen graph. It cannot observe users. |
| Usability test of a clickable prototype | Real behaviour, real confusion. The only method with real users. | High: recruiting, sessions. | **No.** Only a human can run it. The agent can write the test script and tasks. |
| First-click test: is the first click for a task correct? Works from wireframes onward. [seen, search snippet] https://handbook.gitlab.com/handbook/product/ux/ux-research/first-click-testing | Wrong entry point, weak information scent at the start of each step. | Low to medium. Vendor tables say 15 to 30 users [vendor, unverified]. | **Proxy only.** The agent can predict the click, which is weak evidence. |
| Five-second test: show a screen for 5 s, then ask what the viewer remembers. Coined by Christine Perfetti [search snippet]. | Whether a step's purpose is clear at a glance. Poor fit for dense screens. | Low to medium. 20 to 50 users [vendor, unverified]. | **No real value** from an agent. Skip it, or note it as a human follow-up. |

## E. Acceptance criteria per transition (Given/When/Then)
- Given = the precondition state, When = the behaviour, Then = the expected changes. Then-queries must have no side effects. [seen] https://martinfowler.com/bliki/GivenWhenThen.html
- Scenario Outline plus an Examples table runs one scenario with many data sets. It fits guard variants. [search snippet]
- Mapping: **one scenario per transition**.
  - `Given` = the source screen plus the relevant context (filled fields, flags).
  - `When` = the event (click Next, Back, server error).
  - `Then` = the target screen plus the visible data or feedback.
- A transition with no scenario is untested. A scenario with no transition is a missing edge in the model.
- Agent-runnable: **yes**. Generate the scenarios from the manifest, then check both directions of the 1:1 match.

## Proposed checkable validation rules (for `feature-mockup-workflow`)

Prerequisite **R0:** the skill writes a flow manifest: screens (id, type: start / step / decision / terminal-success / terminal-exit / error), transitions (from, event, guard, to), and fields per screen (produces, consumes). All rules below run on this manifest plus the HTML mockups.

**Structure (graph)**
- R1. Exactly one start screen. Every screen is reachable from it (no orphans).
- R2. From every screen, some terminal screen is reachable (option to complete: no deadlock, no trapped loop).
- R3. Every non-terminal screen has at least one forward transition, and at least one way back **or** out (Back, Cancel, Close, Save and exit). Exception: a step after an irreversible submit; mark it `irreversible: true` and the rule then requires a confirm step before it.
- R4. Every terminal screen has no forward transitions and offers a next action (go to the list, start again, close). No blank "Done".
- R5. Every transition target exists. Every button or link in a mockup maps to exactly one transition, and every transition maps to a visible control (no dead buttons, no invisible edges).
- R6. Every transition can fire on some path: its guard is satisfiable given the fields produced on the paths into its source (no dead transitions).
- R7. Guards on the same event from one screen are **complete and exclusive**: every value of the deciding fields leads to exactly one target. An "else" or default branch is present.
- R8. Every loop (for example validation → fix → re-validate) has an exit edge that does not return to the loop.

**Non-happy events (per step)**
- R9. Every step that submits or loads data has error, loading and (where it applies) empty transitions or states, each shown in a mockup.
- R10. Every step with user input defines what Back does to entered data (kept or discarded). Cancel asks to confirm when data would be lost.
- R11. If the flow has more than N steps (for example 3) or is long-running, resume is defined: draft saved, where re-entry lands (history), and what happens to stale data.
- R12. A double submit or repeat of the final action is guarded: the button is disabled or the action is idempotent.
- R13. Session or permission loss in the middle of the flow has a defined target.

**Data flow**
- R14. On every path, every consumed field is produced on an earlier screen of **that** path (no missing data after branch skips).
- R15. No field is collected on two screens of one path unless the second is an explicit edit or review of it (no duplicate entry).
- R16. Every produced field is consumed somewhere: a later screen, the review screen, or the submit payload (no redundant data).
- R17. When the user goes Back and changes a field that decides a branch, the fields that only the old branch produced are either cleared or shown as invalid on review.
- R18. If the flow has a review or summary step, it shows every field from the payload and links to the step that edits each one.

**UX consistency across steps**
- R19. Every step shows its position (step k of n, or a step list) and n matches the path. For branching flows, n is stable or explained.
- R20. Primary-action labels name the result or the next step, not only "Next". Labels are consistent for the same event across steps. (NN/g: generic Next/Previous have weak information scent.)
- R21. A step needing information from an earlier step shows it on screen (recognition, not recall).

**Coverage and traceability**
- R22. Transition coverage: the path set takes every transition at least once, including Back and loop edges (for each edge: the shortest path to its source plus the edge; simple paths alone miss these). Each path is listed with a persona and concrete data.
- R23. Every transition has exactly one Given/When/Then scenario, and every scenario maps to a transition.
- R24. Every spec user story or acceptance criterion maps to at least one path, and every path maps to at least one story (no orphan screens, no uncovered requirements).
- R25. Cognitive walkthrough on the happy path and on each error path: the 4 questions are answered per step. Any "no" is a finding, reported with the step, the question and a proposed fix.

**Reporting (diagnosis)**
- Each failed rule is reported with: the rule id, a counterexample path (start → … → the failing screen), the missing element, and a suggested fix. This follows the BPMN-checker pattern from arXiv 2407.03965.

## Unverified or not seen
- Full text of the van der Aalst soundness papers. The PDF was unreadable through fetch, so the definitions come from search snippets plus Wikipedia.
- The exact definitions of the lost-data and inconsistent-data anti-patterns.
- Sample sizes for first-click and five-second tests (vendor numbers).
- The IxDF heuristic-evaluation page was not fetched. The IxDF cognitive-walkthrough page appeared in search results only.
