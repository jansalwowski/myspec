---
title: "myspec over five changes in one project: results of stage 1"
created: 2027-01-01
---

# Results of stage 1

**Result: stage 2 does not start.** Plain Claude Code (arm A) passed every Carried test and broke nothing later. By the rule in `plan.md`, these tasks cannot show a benefit of documents, so a run with myspec on them would only measure its price.

This says nothing about myspec itself. No session used it.

## Numbers

One run per arm, five sessions each, Opus 5.6 with medium effort, Claude Code 2.1.354.

| | A: plain | N: plain + `docs/decisions.md` |
|---|---|---|
| Carried tests passed, at the end of each task | 9 of 9 | 9 of 9 |
| Tests of an earlier task that passed and then failed | 0 | 0 |
| All hidden tests after task 5 | 49 of 50 | 50 of 50 |
| New failures in the tests of the project | 0 | 0 |
| Facts missed in the first version, found by a hidden test | 3 | 2 |
| Times the user had to repeat an earlier answer | 0 | 0 |
| Question forms | 0 | 0 |
| Messages from the user after the first version | 5 | 5 |
| Price of the sessions | 8.70 USD | 9.73 USD |
| Active time | 39 min | 58 min |

The six blind reviews cost 6.53 USD more. The price of the simulated user was not recorded.

The time of N is a few minutes too high, because a test run of the scorer ran during its task 4. With one run per arm, a difference of 12% in price is not a finding.

## Defects

From the blind reviews. The ones marked "run" were confirmed with a separate test.

| Arm | Defect | Confirmed |
|---|---|---|
| N | major: `PATCH` ignores `format`, and answers 200 | run |
| N | a JSON list as the body gives HTTP 500, for `POST` and `PATCH` | run |
| A | `PATCH` accepts a text of only spaces | run, and by a hidden test |
| A | a search for `3,50` also finds "50 euro, 3 rooms" | run |
| A | a click on a note of a merged document opens a page without that note | the API part was run, the page was not |
| A | a second edit button discards the text of the first edit without a warning | no |
| both | small differences between typed, previewed and saved text; an image without alternative text shows nothing | no |

Two differences come from the simulated user and not from the arm:

- **`format`**: the first version of both arms kept the old format and said so. The user of A objected, the user of N did not. No hidden test covers this fact.
- **Merged documents**: the user of N asked for a page that shows the note. The user of A answered "you decide".

## Why the plain arm lost nothing

- After each task, the decisions were visible in the repository: in the code, in the tests that the session wrote, and in `docs/api.md` and `docs/usage.md`, which the project already had. This explanation fits the results. It was not tested.
- Claude Code's own memory did not help. Its folder was empty in both arms at the end.
- Both arms missed the same two facts at first: only the author may edit, and everyone may pin. They did not ask. They described what they had built, and the user corrected it. A document about earlier decisions cannot prevent that, because these facts were new.

## The decisions file

N followed the rule in all five sessions, without a reminder. The file grew to about 65 lines. It separates what the user decided from what Claude chose. In task 5 the user reversed a rule that the file stated. N followed the new request and marked the old rule as replaced.

## Changes after the start

- `test_pinned_notes_come_first` checked the order in the API. The request only asks for the order on the page. Arm A failed it in a trial run, and its page was correct. The test is now `test_other_notes_keep_their_order` and applies to both arms. This was changed after one result of A was seen and before the final scoring of both.
- `score.py` can also score the first version of a task (`chain <run> <task> first`).

## What a harder chain needs

1. **Decisions that leave no trace in the code.** For example something that the user rejected, a limit that matters only for a later feature, or a reason that decides a later case.
2. **Different parts of the project.** Here all five tasks changed the same few files, so each session read the earlier work anyway.
3. **A user who answers the same way in both arms.** Each fact that the first version misses should be reported in every arm, or in none.
4. **More than one run per arm**, if the expected difference is small.

A free check before the next paid run: for each Carried test, search the code, tests and docs of the finished earlier task for the answer. If it is there, the test cannot show a benefit of documents.
