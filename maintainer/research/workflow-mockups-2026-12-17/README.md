---
title: "Workflow mockups: research for a feature-mockup-workflow skill"
created: 2026-12-17
---

# Workflow mockups: research for a `feature-mockup-workflow` skill

Built in v3.15.0 as `feature-mockup --flow`, a mode of `feature-mockup` and not the separate skill this page proposes.

Read this first. The topic files below hold every source. This page holds the conclusions.

**Problem.** `feature-mockup` builds one screen per file, with its own sample data. A multi-step workflow (a long form, a wizard, an approval flow) built this way has holes. The steps do not connect, and data typed in step 1 never shows in step 4. Branches have no screen, there is no way back, and the review page does not match the steps. Details: [current-skills-audit.md](./current-skills-audit.md).

**Scope.** Research only: rules for workflows, and what they mean for a new skill. No skill design yet.

| File | Topic |
|---|---|
| [building.md](./building.md) | Modelling a workflow, splitting steps, state, checklists |
| [issues.md](./issues.md) | About 60 failure modes in 8 groups, abandonment numbers, WCAG rules |
| [ux-patterns.md](./ux-patterns.md) | 14 patterns: wizard or task list, stepper, Back, save and resume, review, confirmation, validation, a11y |
| [validation.md](./validation.md) | Graph, data-flow and path checks; 25 checkable rules (R1 to R25) |
| [diagnosis.md](./diagnosis.md) | Symptom to cause table, design-time and run-time methods, severity |
| [fixing.md](./fixing.md) | Problem to fix table, case studies with numbers, safe iteration |
| [multiscreen-consistency.md](./multiscreen-consistency.md) | How designers and AI tools keep many screens consistent; one file or many |
| [current-skills-audit.md](./current-skills-audit.md) | Gaps in `feature-mockup` and `feature-mockup-review`, integration points |

Source markers in the topic files: [F] or [opened] or [V] means the page was read. [S] means a search snippet only. [U], [I], [D] or [derived] means our own inference.

## 1. The main finding

Every source that deals with this problem gives the same answer: **model the flow before you draw screens.** The sources are NN/g wireflows, Balsamiq, GOV.UK, statecharts, and the AI tools Relume, Lovable, Bolt and Stitch. AI tools that generate screens one at a time fail exactly as we do. A Google Stitch forum reply says that "the model treats each screen as a brand-new, isolated canvas". The fix that all of them use is a written plan that every screen reads.

For an agent, the plan must be machine-readable. With a flow model (screens, transitions, data per screen), most holes become cheap graph checks. Without it, a reviewer can only look at screenshots.

```mermaid
flowchart LR
  G[Goal and task analysis] --> Q[Question protocol<br/>every field: why, who, used where]
  Q --> F[Flow model<br/>screens, transitions, guards]
  F --> D[Data ledger<br/>each screen: collects / uses]
  D --> S[State matrix<br/>screen x state]
  S --> P[Prototype<br/>shared state, route table]
  P --> V[Checks<br/>graph, data, paths, walkthrough]
  V -- finding --> F
```

## 2. Most important rules for workflows

Each rule has its source in the topic file named in brackets.

### Model
1. **Start from the user's goal.** Split it into tasks and subtasks, with a plan for order and conditions at each level (NN/g task analysis). [building]
2. **Write a question protocol first.** Keep a field only if you know why you need it, who answers it, how you check it and where it is used (GOV.UK). [building, fixing]
3. **Model the flow as a state machine.** It has 1 start, at least 1 end, guarded transitions and a default transition at every branch point. All collected data lives in one shared object that only transitions change (Harel, XState). [building, validation]
4. **Choose the shape on purpose.** A wizard fits a fixed order, novice users and rare tasks. A task list fits long, multi-session work done in any order (NN/g, GOV.UK). A wizard for an any-order task is a design defect. [ux-patterns]

### Steps
5. **Start with one thing per page.** Merge pages only on evidence. One question may need several fields (GOV.UK). [building]
6. **Put eligibility questions first.** Users who are not eligible stop early. Use branching so each user sees only questions that apply to them. [building]
7. **Never ask for the same data twice.** Prefill it instead. WCAG 3.3.7 (Level A) requires this. [issues]
8. **Count fields, not only steps.** The average checkout has 11.3 fields, and about 8 are needed (Baymard). [building, fixing]
9. **Make each step self-sufficient.** Show earlier answers where a step needs them (NN/g). [ux-patterns]

### Navigation and state
10. **Every step has Back.** Back returns the user to the previous page as they last saw it, and browser Back works. 59% of e-commerce sites break this, and it causes abandonment (Baymard). [issues]
11. **Guard one-time actions.** Back or reload after a payment or submit shows a message and never repeats the action (GOV.UK). [ux-patterns]
12. **Save as the user goes.** Long flows support save and resume and say where the user lands on return. A time limit can be turned off or extended, with a warning (WCAG 2.2.1). [ux-patterns, issues]

### Ending
13. **End with "Check your answers".** Each answer has a Change link. Continue returns to the review page, and new branch questions are asked before that return. Skipped optional answers show "Not provided" (GOV.UK). WCAG 3.3.4 requires a review or undo for legal and financial submissions. [ux-patterns, issues]
14. **End with a confirmation page.** It shows a reference number, what happens next and when, a contact, and a way to keep a record (GOV.UK). [ux-patterns]

### Feedback
15. **Each async step has loading, success and failure states.** An error keeps the values the user entered. [ux-patterns, multiscreen-consistency]
16. **Pick one validation timing per project and use it on every step.** GOV.UK validates on submit. Baymard and Smashing validate when the user leaves a field ("reward early, punish late"). Never disable Continue for invalid input. [ux-patterns]
17. **Show progress honestly.** Show "Step N of M" only when M is reliable. With branches, use theme labels, "about N" or a progress bar. [ux-patterns]
18. **Use the same button labels, button positions and heading pattern on every step.** The primary button names the next action. [ux-patterns]

### Accessibility
19. **Each step needs a page title and focus handling.** The page title reads "Step N of M: name", with an "Error: " prefix when there are errors. On every step change, including Back, focus moves to the step heading. An error summary appears above the heading and receives focus (W3C WAI, GOV.UK, VA). [ux-patterns]

### Multiple people
20. **Every person in a multi-person flow has a screen for each status they can see.** Examples: submitter waiting, approver inbox, decision, rejected and resubmit, expired. Published guidance here is thin. [ux-patterns, fixing]

## 3. Common issues (summary)

Full taxonomy with examples: [issues.md](./issues.md).

| Group | Typical holes |
|---|---|
| Structure | Dead end, orphan screen, branch with no screen, branch that never rejoins, no Back, browser Back breaks the flow |
| Data | Used before collected (a branch skipped it), asked twice, collected and never used, stale answers on a branch the user left |
| Validation | Errors only at the end, generic messages (98% of sites), Continue disabled with no reason |
| State | No loading or failure state for submit, no save and resume, session timeout loses data |
| Feedback | Progress count wrong on some paths, no confirmation or next steps |
| Review | Review page misses fields, Change link restarts the flow |
| Accessibility | Focus not moved, errors not announced, the same title on every step |
| Cross-screen consistency | Labels, button text or field names differ between steps; summary data does not match earlier input |

Why users abandon a checkout (Baymard, US): 40% extra costs, 19% distrust, 18% forced account, 17% too long or complicated, 17% errors or crashes. The average abandonment rate is 70.22%.

## 4. How to validate a workflow before it is built

Run the cheapest checks first. Details and rules R1 to R25: [validation.md](./validation.md).

| Layer | Checks | Can an agent run it on mockups? |
|---|---|---|
| Graph | Every screen reachable; from every screen an end is reachable; no dead ends; guards at each branch cover every case with a default; every loop has an exit; every button maps to a transition and every transition to a button | Yes, mechanical |
| Soundness (van der Aalst) | The user can always finish; nothing is still pending when the flow ends; every transition can fire on some path | Yes, mechanical |
| Data flow | On every path, every field is collected before it is used; no field is collected twice; every collected field is used; review shows every submitted field | Yes, with a data ledger |
| Paths | Walk a path set that takes every transition at least once, plus Back, cancel, resume, timeout, server error and double submit on each step | Yes, heuristic |
| Acceptance | One Given/When/Then per transition, matched 1:1 both ways | Yes |
| Walkthrough | NN/g cognitive walkthrough: 4 questions per step, any "no" fails the step; Nielsen heuristics per transition | Partly (judgement) |
| Real users | Usability test of the clickable prototype, first-click test | No; the agent writes the script |

Report each failed rule the way a 2024 BPMN soundness checker does: the rule, the path that reaches the problem, what is missing, and a proposed fix.

## 5. How to diagnose an invalid workflow

Details: [diagnosis.md](./diagnosis.md).

- **Analytics show where a flow fails, not why.** Confirm each symptom with a second source before you call it a diagnosis (NN/g triangulation, GOV.UK).
- **At design time,** compute the checks from the flow model and data ledger instead of judging screenshots. Examples:
  - A summary that shows a value never asked on some path means data is used before it is collected.
  - A screen with no requirement behind it means scope creep.
- **At run time,** use these sources together:
  - step funnel and completion rate, without users who failed eligibility;
  - field-level analytics: abandons, error counts, field returns, time per field;
  - rage clicks and dead clicks;
  - support tickets grouped by step.
  The spec should list the analytics events to add.
- **Severity:** use Nielsen's 0 to 4 scale. For workflows, the proposed mapping is:
  - 4: the user cannot finish, or data is lost.
  - 3: the user needs outside help or many retries.
  - Raise one level for problems on the happy path, up to 4. Lower one level only for a rare branch that also has an easy workaround.
  - A finding where the user cannot finish or loses data stays at level 4, however rare the path.
  - Any level 4 blocks the mockup.
- **Each finding gives:** symptom, location (screen, transition or field), suspected cause, evidence, severity, and how to confirm it.

## 6. How to fix and improve

Details and case studies: [fixing.md](./fixing.md).

- **Remove before you restructure.** Use the question protocol, ask once, put eligibility first, and simplify before you add a task list.
- **Fixes that sources measured:**
  - Optional account instead of a forced one: +45% purchasers (Spool, "$300 million button").
  - Removing one field: about $12M a year at Expedia (search result only); conversion 5.50% to 9.95% in a Zuko case (vendor data).
  - Inline validation on blur: +22% success and -42% time (Wroblewski, only 22 users).
  - A progress bar alone made no difference to completion (GOV.UK Carer's Allowance).
- **Iterate safely:**
  - Diagnose first, then change one thing.
  - After any fix, walk every path again, not only the fixed one.
  - Check again that data still reaches later steps.
  - Check again that the review page covers every branch and that Change links return to it.
  - Check again that no answer is left on a branch the user has left.
- **Fix at the flow level first.** Then make components and tokens consistent, then polish (v0 design-drift post).

## 7. What this means for `feature-mockup-workflow`

These are inputs for the spec, not decisions.

1. **A flow model comes before any screen.** It describes screens, transitions with guards, start and end screens, and for each screen the fields it collects and uses. It is a file that a script can check. It also serves as the wireflow that a person reviews first.
2. **One shared data model.** The data entered in step 1 is what step 4 and the review page show. Today each mockup file has its own sample data.
3. **A state matrix.** Each screen is listed against each state: default, loading, validation error, server error, empty, success. Each cell has a trigger, a visible result and an available action.
4. **Artifact structure.** We found no source that recommends one file per screen for a multi-step flow. The research points to one HTML prototype with:
   - a route table,
   - a shared state object,
   - hash deep links to each step,
   - a state switcher for review.

   The cost is a large file, and an error in one screen can break all of them. A hybrid keeps the screens as separate fragments, joined by a build step. This choice affects the current `feature-mockup` output contract.
5. **Mechanical checks before review.** Run the graph, soundness, data-flow and path checks from section 4. A `flows.md` catalog in `feature-mockup-review` could hold the judgement checks.
6. **Walk the journeys in `scenarios.md`.** Use them as paths to test, not only as sample data.

### Decisions the sources leave open

The skill or the project must choose:
- What to do with answers on a branch that the user later leaves: clear them, keep them hidden, or mark them invalid on review.
- How a skipped step looks in a stepper.
- Validation timing: on submit or when the user leaves the field.
- Whether visited steps in a stepper can be clicked.
- Rules for multi-person and async flows.
- One HTML prototype or one file per screen, and how either fits the existing `feature-mockup` conventions and `mockup-design.md` headings (a config contract, see [conventions.md](../../conventions.md#config-contracts-between-blueprints-and-skills)).

## 8. Direction agreed (2026-12-17)

The maintainer agreed to this shape after the research.

1. **The flow model belongs to the spec stage, not the mockup stage.** `feature-spec` writes it, because the flow matters to the code even when a feature has no mockups. A missing branch found later goes back to the spec, and is not patched only in the mockups.
2. **It is for bigger features only:** 3 or more steps, or any branch. Smaller features keep today's path.
3. **`feature-mockup-workflow` owns the flow, not the screens.** It reads the flow model, builds one shared fixture (one data journey, extending `seed.json`), and uses the `feature-mockup` build loop for each screen. Screens stay in the project's own mockup format. This keeps the skill stack-agnostic and avoids two mockup builders that drift apart.
4. **A checker script comes first.** It runs the graph and data-flow rules (section 4) on the flow model. Then it checks that the links in the mockups match the transitions. It runs with no LLM call, and it also helps the existing per-screen mockups.
5. **`feature-mockup-review` gets a `flows.md` catalog** for the judgement checks: walkthrough questions, consistency between steps, and progress honesty.
6. **An eval proves it works.** It uses a sample multi-step feature with known holes, and the new path must find them.

```mermaid
flowchart LR
  SP[feature-spec<br/>spec.md + scenarios.md] --> FM[flow model<br/>screens, transitions, collects/uses]
  FM --> CK{flow-check script}
  CK -- hole --> SP
  CK -- clean --> MW[feature-mockup-workflow<br/>shared fixture]
  MW --> BL[feature-mockup build loop<br/>per screen, project format]
  BL --> CK2{flow-check:<br/>links match transitions}
  CK2 --> RV[feature-mockup-review<br/>+ flows.md]
```

Still open: the file format and location of the flow model, what triggers it inside `feature-spec`, and the decisions in section 7.

## Limits of this research

- Some sources could not be read in full: the van der Aalst soundness papers, the HEART paper, and some Baymard pages behind a paywall. Those points come from search snippets and are marked in the topic files.
- Claims about AI tools come mostly from vendor pages or reviews written by competitors.
- No source names "a branch with no screen" or "data used before it is collected" as a UI defect. These rules come from workflow-net theory and our own reasoning. They are the gap the new skill would close.
