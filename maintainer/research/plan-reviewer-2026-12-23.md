---
title: "Does a plan need a second reader? (#808)"
created: 2026-12-23
---

# Does a plan need a second reader?

The author of an implementation plan is also its only reviewer. #808 asked whether a fresh reviewer finds defects that the author's self-check (feature-plan Step 4.6) misses.

**Decision:** no reviewer stage. The self-check got one new item instead: break each planned behavior once and check that the named test fails.

## Setup

- A Flask billing app with an approved spec and tech-spec: 10 requirements, 7 acceptance criteria, 7 steps, 15 files. All runs used Sonnet, one feature and one language.
- The planner and the reviewer could run code in a sandbox.
- 34 acceptance tests were written from the spec before any plan was read.

## Results

**Do defects survive the self-check?** Four plans of 875 to 985 lines were written with the old text and built word for word. All 34 acceptance tests passed on all 4 builds.

**What does a fresh reviewer add?** Eight reviews (2 per plan, about $0.30 each) found no wrong code. They found tests that pass without the behavior they name, in all 4 plans. Example: the export test used an unpaid invoice, where the total and the balance are equal.

**Planted defects.** Five defects were planted in one plan: a silent scope cut, a test and code that disagree, a rule that is too narrow, a "Touch only" line that forbids the task's own change, and a moved export column.

| Check | Planted defects fixed or found | Weak export and API tests fixed | Cost per run |
|---|---|---|---|
| Old self-check | 5 of 5, in 3 of 3 runs | 0 of 3 runs | $0.33 to $0.39 |
| Fresh reviewer | 5 of 5, in 3 of 3 runs | not reported in 3 runs | $0.28 to $0.32 |
| New self-check | 5 of 5, in 6 of 6 runs | 6 of 6 runs | $0.53 to $0.76 |

**New plans with the new item.** Four more plans were written with it. All 4 builds passed the 34 acceptance tests.

| | Old text, 4 plans | New text, 4 plans |
|---|---|---|
| Cost of one plan | $0.86 to $0.96 | $0.87 to $1.22 |
| Time for one plan | 228 to 275 s | 260 to 405 s |
| Plans where a reviewer still found a weak test | 4 | 2 |
| Small code changes that no test noticed | 20 of 189 | 16 of 186 |

## When to build the code (#857)

The new item needs the planned code to run once. The old text also asked for that before the plan was written, so a planner could build a feature twice. #857 moved the build: only a risky algorithm or library call runs before the plan, and the self-check runs the plan's own snippets once.

| Sonnet | Old text | New text |
|---|---|---|
| Sessions that built the feature before the plan | 7 of 7 | 0 of 7 |
| Cost, small feature (1 endpoint, 1 page change) | $0.53 to $0.71 (4 runs) | $0.56 to $0.67 (4 runs) |
| Cost, the feature above | $1.20 to $1.27 (3 runs) | $0.85 to $1.31 (3 runs) |
| Acceptance tests passed after a build of 3 plans | 100 of 102 | 102 of 102 |
| Small-feature sessions that left scratch files | 3 of 4 | 0 of 4 |

The cost of a small feature did not change. In 3 of 4 small runs, the later build also found a mistake in the written plan, such as a wrong number of failing tests.

## Limits

- The last row is a small difference and can be chance. The comparison on the same plan is the stronger evidence.
- The planted-defect runs of the self-check started in a fresh session, so the author's bias was not tested there. The four built plans did have that bias, and no wrong code was left in them.
- In the planning test (four new plans), the item's example named an export test like the one in this app. The shipped text uses another example. The planted-defect runs used the shipped example. The first three did not have the section "Breaking the behavior" yet (how to make the copy, a green run first, no real services). The PR review asked for it, and the last three had it.
- The list of typical causes in the new item comes from the weak tests that the reviewers found in this same app. In another project the gain can be smaller.
- Two reviewer runs went on after `mktemp` failed and ran the tests in the wrong folder. The new item therefore tells the planner to join the commands with `&&`.
- `evals/feature-plan-self-check` has a plan with one task. The old and the new text both pass it 5 of 5, so it guards the check and does not show the gain.
