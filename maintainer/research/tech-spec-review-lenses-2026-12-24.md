---
title: "Do several focused reviewers find more in a tech-spec? (#677)"
created: 2026-12-24
---

# Do several focused reviewers find more in a tech-spec?

`feature-tech-spec-review` sends the tech-spec to one fresh reviewer. #677 asked for an option with several reviewers, each with one focus, and a controller that checks and merges their findings.

**Decision:** no lens option. The reviewer got one new line instead: read the code the tech-spec names, then search for every other place that uses the same tables, states and events.

## Setup

- Two invented apps. App 1: a waitlist for a class-booking app (TypeScript, about 350 lines of code, 13 requirements). App 2: a price import (Python, 6 requirements).
- The defects and the scoring rule were written before the runs that they score. A defect counts as found when the final output states it, at any severity.
- Arm A is one reviewer with the shipped prompt. Arm B is four reviewers (data, interfaces, failure handling, conformance) and a controller. Arm C is two reviewers with the shipped prompt and the same controller. Same model for all agents of an arm, 3 runs per arm.
- "Clear gain" was set as: B finds at least 1.0 more defects per run than A and than C, with no more false findings than A.
- Opus graded the final reviews of app 1 (harder set) without knowing the arm.

## Results: one reviewer against four

The first set of 10 defects was too easy: Sonnet, arm A, found 10 of 10 in 3 of 3 runs. Arms B and C did not run on it. A harder set of 10 replaced it: 8 of them need knowledge of the code or of what a retry, a rollback or a driver does.

| Harder set, 10 defects | A: one | C: two + controller | B: four + controller |
|---|---|---|---|
| Sonnet, found per run | 10, 10, 10 | 10, 9, 10 | 9, 10, 10 |
| Sonnet, other valid findings per run | 2.0 | 3.3 | 7.0 |
| Sonnet, false findings | 0 | 0 | 0 |
| Sonnet, cost per run | $0.25 | $0.79 | $1.26 |
| Haiku, found per run | 5, 7, 6 | 8, 7, 8 | 8, 8, 10 |
| Haiku, false findings in 3 runs | 1 | 4 | 3 |
| Haiku, cost per run | $0.04 | $0.10 | $0.14 |

- **Sonnet:** no gain, at 5 times the cost. The only planted defect that any Sonnet review missed was a `count(*)` that the driver returns as a string (found in 6 of 9 single reviews). The four reviewers missed it in one run too.
- B's extra findings on Sonnet are mostly Medium and Low: a job that gives up after its last retry, a slow mail provider, missing tests, a gap in the state diagram. On app 2 a single Sonnet reviewer found the job that gives up in 3 of 3 runs.
- **Haiku:** more reviewers help, but two plain ones give over half of the gain, and B has more false findings than A. By the rule above this is no clear gain.

## Results: the new line

A single Haiku reviewer almost always missed the same kind of defect: existing code that the tech-spec does not name. Examples: a function that deletes members breaks on the new foreign key; another one cancels bookings without an event. The reviewer steps never said to read the code.

Two defects of this kind were added to app 2 before any run on that version. Single reviews that found them:

| Haiku, 9 reviews per cell | Old text | New text |
|---|---|---|
| App 1: member merge breaks | 0 | 7 |
| App 1: deactivation frees a seat silently | 1 | 7 |
| App 1: a moved class is not handled | 3 | 9 |
| App 2: supplier delete breaks | 2 | 9 |
| App 2: the search index keeps old prices | 4 | 9 |
| Findings per review, app 1 / app 2 | 12.6 / 14.8 | 16.2 / 16.7 |
| Cost per review, app 1 / app 2 | $0.041 / $0.023 | $0.045 / $0.021 |

In a blind grading of 5 old and 5 new Haiku reviews of app 1, the mean went from 5.8 to 9.0 of 10, with 2 false findings in the old ones and 1 in the new ones. So one Haiku reviewer with the new line does about as well as four without it (8.7), at a third of the cost.

Sonnet found all of these defects with both texts (3 of 3 new reviews per app). Findings and cost did not change much: 12.3 to 11.3 per review on app 1, 15.7 to 16.3 on app 2.

## Limits

- Both apps are small and invented, and the longest tech-spec has about 180 lines. In a large repository or a very long tech-spec, one reviewer can lose depth that these runs do not show.
- Sonnet was near the maximum, so these runs can show that lenses add nothing here, not that they never do. Opus was not tested.
- The table of the new line is scored by a text match on the function name or the topic. A sample of the hits was read, and they were real findings.
- The arms with 3 runs are small (P007 asks for 15 per side). The Haiku difference between B and C can be chance.
- The new line was written after reading the misses on app 1. App 2 is the check that it is not fitted to them, but the same author planted its defects.
- The reviewers ran as separate `claude -p` sessions with the reviewer prompt, not as subagents of the skill.

## If this comes back

Ask for data from a real project where the reviewer missed something that a focused reviewer finds. The option would then need its own setting: `orchestration.checkLenses` names reviewers of a code diff. The smallest form is a list `orchestration.techSpecLenses`, empty by default.
