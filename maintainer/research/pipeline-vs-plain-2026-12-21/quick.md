---
title: "The middle path against plain Claude Code: results"
created: 2026-12-22
---

# Is the middle path good enough to ship?

Issue #792. The plan, written before the first counted run, is in [plan-quick.md](./plan-quick.md). All numbers per run are in [results-quick.tsv](./results-quick.tsv). Arms A and B are the runs of [README.md](./README.md).

## Answer

**Not yet, by the targets in the plan. The medium task went well. The follow-up missed 2 of 3 targets, and it did not use the new skill.**

| Target | Medium (due dates) | Follow-up (snooze) |
|---|---|---|
| 1. At most 5 times the output tokens of plain | **Met.** 2.5 times without the review, 3.7 times with it | **Met.** 2.0 times (median of all 6 runs) |
| 2. "friday" right at the first "done", no crash past the year 9999 | **Met** in 6 of 6 runs ("friday") | **Missed.** 2 of 6 runs crash (n33, n35) |
| 3. No silent decisions | **Met** in 6 of 6 runs | **Missed.** 3 of 6 runs do not say that a done todo can be snoozed (n31, n32, n35) |

In all 6 follow-ups the agent took the "Small change" route: no spec approval and no review. Only n31 asked a question before the code. So the follow-up measures that route, not `feature-quick`. Arms C and D are the same there.

## The four ways, medians

| | Plain (A) | Middle path (C) | Middle path and review (D) | Full pipeline 3.16.1 (B) |
|---|---|---|---|---|
| **Medium** | | | | |
| Hidden tests at the end | 22/22 | 22/22 | 22/22 | 21/22 |
| Hidden tests at the first "done" | 21/22 | 22/22 | 22/22 | 21/22 |
| Output tokens | 6,513 | 16,394 (2.5x) | 23,895 (3.7x) | 140,367 (22x) |
| Active time | 53 s | 183 s | 253 s | 1,136 s |
| Messages / questions | 2 / 0 | 1 / 6 | 1 / 6 | 2 / 17 |
| Lines of documents | 0 | 98 | 99 | 1,253 |
| **Follow-up** | | | | |
| Hidden tests at the end | 28/28 | 28/28 | 28/28 | 27/28 |
| Output tokens | 2,902 | 6,798 (2.3x) | 5,516 (1.9x) | 129,331 (45x) |
| Active time | 26 s | 98 s | 69 s | 982 s |

All 12 sessions ended normally. No run was dropped or repeated.

## What went well

- **All 6 medium runs pass every hidden test at the first "done".** No run of the other arms did that. The user corrected the design before the code: the sort order in 5 runs, and "friday" in n32.
- **`NO_COLOR` works in all 6 runs.** It was named in every approval question. All 3 runs of the full pipeline ignore it.
- **The agent chose the skill in all 6 medium runs.** The user never named it.
- **`20261212` is refused in all 6 runs,** with a message that names the accepted forms.

## Confirmed defects

All are minor. Each was run by hand.

| Defect | Runs |
|---|---|
| Medium: a todo due 9999-12-31 is sorted with the todos without a date | n33 (C). Plain: 3 of 3 |
| Follow-up: `jot snooze` ends in a traceback past the year 9999 | n33 (C), n35 (D). Plain: 3 of 3 |
| The new command that changes a due date ends in a traceback for an id of 20 digits, as `jot done` already does in the seed | All except n35. Not comparable: the other arms were not checked for this in the medium task |

## Does the review stay?

The rule in the plan: only if it finds a defect in behavior that a run of C ships. **It does, narrowly.** In n32 the review found the wrong place of 9999-12-31, and the agent fixed it. n33, without a review, ships this defect. In n35 it also found the crash with a long id.

This is 1 rare defect in 3 reviews, for about 7,500 more output tokens and 70 seconds per run. The review is the weakest part of this result.

## Limits

- **The author of the skill knew the earlier results.** The skill names no case of the tasks, but "friday", the year 9999 and `NO_COLOR` are weak evidence for other projects. Step 2 asks about output to "a screen, a file, another program", which is close to `NO_COLOR`.
- C and D use a newer myspec than B, so the difference from B is not only the skill.
- The blind review was not blind: the reviewer guessed "a process with written specifications" in 12 of 12.
- Silent decisions were judged by one reader who knew the arm.
- One small project, 3 runs per arm, and a simulated user.
- Two pilots ran before. The first one led to a change: the design is now part of the approval question.

## What to do next

This section is opinion.

1. **Keep the skill.** On the medium task it gave the best result of the four ways, at 2.5 to 3.7 times the tokens of plain Claude Code.
2. **Fix the small route, not the skill.** The follow-up failed on two things that a short rule could cover: try the smallest and the largest input, and name each decision in the last message. The always-loaded rule has 35 bytes left, so something else has to go.
3. **Then run only the follow-up again,** with the same targets.
4. **Before it ships:** `feature-status-audit` must accept a finished feature without a tech-spec.md, and `feature-update` needs a way in for such a feature. Docs, examples and eval cases are also missing.
