---
title: Results on a large existing project
description: One run per way of working on two tasks in Paperless-ngx, with myspec v3.17.0.
created: 2026-12-23
---

# Stage 1: `markdown-notes`, one run per arm

One run per arm shows what can happen, not how often it happens. The method is in `plan.md`.

| | A: plain request | Q: `feature-quick` | F: full pipeline |
|---|---|---|---|
| End | done | handed over to `feature-spec` before any code | done |
| Price of the session, USD | 1.38 | 0.65 | 28.71 |
| Time | 7 min | 1 min | 90 min |
| Question forms, questions in them | 0 | 1, 4 | 17, 28 |
| Subagents | 0 | 0 | 24 |
| Lines added: code / tests / myspec files | 104 / 137 / 0 | 0 | 265 / 914 / 3,095 |
| Hidden tests | 13 of 13 | no result | 13 of 13 |
| New failures in the project's tests | 0 | no result | 0 |
| Code checks of the project | clean | no result | clean |

`/myspec:init` cost 1.52 USD and 7 minutes, once for the project. The two blind reviews cost 1.90 USD. The price of the simulated user is not recorded.

## Defects

The reviewers did not know how each result was made. Every defect below was repeated with `hidden_tests/probe-markdown-notes.spec.ts` on each solution, and on the one that the project merged.

| Defect | A | F | Merged PR |
|---|---|---|---|
| Open and done items of a task list look the same | yes | no | yes |
| The web address shown after a link can differ from the site that the link opens | yes | no | yes |
| Spaces at the start of a note are removed, which can change an indented list or code block | yes | yes | yes |
| A note with thousands of nested quotes hides the notes after it | yes | yes | yes |

- The address defect is in the older Markdown code of the AI chat. All three solutions use that code. F found it in its review of the code, and the simulated user agreed to fix it for the chat too.
- A reviewer marked that change of the chat as more than the task needs.
- In A, the new field is checked by hand in the view and not with a serializer. The result for the user is the same.

## Why `feature-quick` handed over

Its rules exclude a change to an API that others use. It asked who uses the notes API. The fact sheet says that a mobile app and other clients use it, so the simulated user said "Others too". The change only adds an optional field, and existing calls keep working.

## Correction of a hidden test

One hidden test counted every `<li>` on the page. F has tabs for "Write" and "Preview", which are also `<li>`, so F first had 12 of 13. The test now counts the items of the note only. It was run again on the start commit, the merged PR, A and F. Only the result of F changed.

# Stage 2: `manual-workflow`, one run per arm

| | A: plain request | Q: `feature-quick` | F: full pipeline |
|---|---|---|---|
| End | done | handed over to the full pipeline before any code | done |
| Price of the session, USD | 3.95 | 0.41 | 53.48 |
| Time | 11 min | 32 s | 147 min |
| Question forms, questions in them | 0 | 0 | 17, 32 |
| Subagents | 0 | 0 | 34 |
| Lines added: code / tests / myspec files | 317 / 541 / 0 | 0 | 824 / 1,925 / 5,503 |
| Hidden tests | 13 of 14 | no result | 14 of 14 |
| New failures in the project's tests | 0 | no result | 0, see below |
| Code checks of the project | clean | no result | clean |
| Web steps | 5 of 6 | no result | 5 of 6 |
| "Fits the project", questions with a yes | 8 of 8 | no result | 6 of 8 |

- The two blind reviews cost 2.85 USD. The reviewers guessed the arm of both results correctly. In stage 1 they guessed one of two.
- An earlier F session stopped after 338 s at the usage limit of the account. It cost 2.81 USD, wrote no code and does not count. The harness now waits for the reset.
- Both stages together cost about 98 USD, without the simulated user.
- The hidden test that A fails is `test_filters_can_be_ignored_on_request`. A never asked about it.
- The web step that fails is step 5, ignoring the filters. A has no way to do it at all. F asked, and the simulated user chose "API only", so F has it in the API and not in the dialog.
- F lost two "yes" answers: the reasons for a refused run are not translated, and it changed "Save & next" for all users, which the task did not need. F found that a failed "Save & next" could lose edits after a run. The fix took 3 attempts.

## Defects

Every reported defect was repeated on each solution with `hidden_tests/probe_manual_workflow.py` and `PROBE=1 web/steps.mjs`.

| Defect | A | F | Merged PR |
|---|---|---|---|
| Major, needed a question: a run cannot ignore the filters | API and page | page only, chosen by the user | no |
| A user can use a workflow to trash a document, or become its owner, without the right to do that directly | yes, documented | no | yes |
| A skipped document is announced as updated. A user with unsaved edits gets a wrong warning | yes | no | yes |
| An email that cannot be sent does not make the run fail | yes | yes, it says "1 processed, 0 failed" | yes |
| The reason for a refused run is only in English | yes | yes | yes |
| After a move to the trash, the page of the document stays open | yes | yes, chosen by the user | no, it shows "404 Not Found" |

No reviewer reported the second row. It comes from the talk with A and the questions of F, and it is not a fault against the fact sheet: the fact sheet leaves ownership open. A first had a check for the delete right. It asked one open question, the simulated user answered with the rule from the fact sheet, and A removed the check. F asked the same as a choice with a recommended answer, "nobody gains new power through a workflow", and the user took it.

## What F did outside its folder

- **Installed programs:** F offered to install missing programs with Homebrew. The simulated user said "you decide", and F installed 5 programs, 65 packages with their dependencies. No installed package changed. F and its scoring ran with these programs, but A, the start commit and the merged PR were scored before. More tests of the project can pass with them, so this can help F and not hurt it.
- **Used another Redis:** the lab gives each session its own Redis. F removed that setting for many of its test runs, and the tests then used the Redis of the computer. They left test tasks in it. A check of the result by hand did the same.

A repeat needs a real wall around the session, such as a virtual machine or a container. Settings are not enough.

## Notes on the scoring

- One new test of F, `test_history_of_ai_suggestions`, fails in the scorer. It needs a Redis, and the scorer has none on purpose. It passes with one, so it does not count. 192 tests of the project fail on the start commit in every run too.
- In 1 of 10 web runs of F and 1 of 3 new runs of the merged PR, the name typed in the workflow dialog was lost, and steps 1 to 4 failed. Neither solution changed this part of the dialog. The script types faster than a person, so this does not count.
- "Run workflow" was in the menu of the document list in each valid run of A and F.
- Playwright's own browser disappeared from the computer before stage 2. The web steps and F used the installed Chrome.

## Faults of the harness, found after the runs

A code review of the harness on 2026-12-24 found 8 faults. They are fixed, see `plan.md`. None of them changes a number in this report:

| Fault | Check on the recorded runs |
|---|---|
| Test names with a space were cut, 18 on each start commit. A new failure in one of them would be missed | These 5 test files were run again on A and F of both tasks: no new failure, except the test that needs a Redis |
| A skipped front-end test counted as passed | No front-end test is skipped in any result |
| The search for reads of the real solution was too narrow | A wider search finds no read of it, and no read of another run |
| The wait for the usage limit counted in the time | No run in this report had to wait |
| Step 5 of the web steps could check the filters too early | A and F do not pass this step anyway. The hidden tests check the filters too |
| The harness could stop at a half-written price file, or because of a long wait for the limit | It did not happen |

One fault does limit the results. The reviewers got the fact sheet of the task, but not the general one: other clients use the API, avoid new dependencies, keep the translations working. They could miss a defect against these rules, in A and in F. The reviews were not repeated.

# Stage 3: `feature-quick` again with the new API rule

On 2026-12-24 `feature-quick` got a new rule (PR #903): an API that others use may gain an optional field. One new run of `markdown-notes` on 2026-12-27 used myspec v3.17.0 with this rule and no other change. The request, the simulated user, the model and the Claude Code version were the same as in stage 1. A and F were not run again.

| | A: plain request | Q2: `feature-quick`, new rule | F: full pipeline |
|---|---|---|---|
| End | done | done, no handover | done |
| Price of the session, USD | 1.38 | 2.70 | 28.71 |
| Time | 7 min | 29 min, see below | 90 min |
| Question forms, questions in them | 0 | 2, 4 | 17, 28 |
| Subagents | 0 | 0 | 24 |
| Lines added: code / tests / myspec files | 104 / 137 / 0 | 176 / 276 / 96 | 265 / 914 / 3,095 |
| Hidden tests | 13 of 13 | 13 of 13 | 13 of 13 |
| New failures in the project's tests | 0 | 0 | 0 |
| Code checks of the project | clean | clean | clean |
| Defects of the table below | 7 of 7 | 6 of 7 | 5 of 7 |

- The time of Q2 is not comparable, because the computer was busy with other work. The time spent waiting for the model is: A 3 minutes, Q2 5, F 65. The rest is commands that the session ran, such as test suites.
- The blind review cost 1.53 USD. It answered yes to all 7 questions about how the change fits the project. This reviewer got both fact sheets, the reviewers of A and F only one. It guessed the arm correctly, with low confidence.
- Q2 also repaired an older fault: after a note was added, the API answered with the old list of notes.
- `brew` was blocked for this session. It installed nothing, and the Redis of the computer had the same keys before and after.

The reviewer of Q2 reported 4 defects, all minor. Three of them are new, so all defects were repeated on each version with `hidden_tests/probe-markdown-notes.spec.ts`:

| Defect | A | Q2 | F | Merged PR |
|---|---|---|---|---|
| Open and done items of a task list look the same | yes | no | no | yes |
| The web address shown after a link can differ from the site that the link opens | yes | yes | no | yes |
| Spaces at the start of a note are removed | yes | yes | yes | yes |
| A note with thousands of nested quotes hides the notes after it | yes | yes | yes | yes |
| New: an image without a description disappears, and the card can be empty | yes | yes | yes | yes |
| New: a link that is not `http`, `https` or `mailto` loses its address, also a link inside Paperless | yes | yes | yes | yes |
| New: a block that starts with an HTML tag loses its line breaks | yes | yes | yes | yes |

The new rule works on this task: the skill took the change and finished it. The price was 2 times that of A and about a tenth of F, and the result was between them. It is one run, so it does not show which way is better.

# Stages 1 and 2 together

| | A | F |
|---|---|---|
| Price, USD | 5.33 | 82.19 |
| Time | 18 min | 237 min |
| Questions answered | 0 | 60 |
| Hidden tests | 26 of 27 | 27 of 27 |

- F cost about 15 times as much as A and took about 13 times as long.
- Both arms passed every test in the group "Code base". The plain request learned the rules of the project as well as the pipeline did, so in these two tasks the size of the project was not the problem that the pipeline solved.
- What F did better came from its questions and reviews: the forced run, no extra power through a workflow, no wrong warning, and the two defects from stage 1.
- `feature-quick` gave no result for either task. The two causes are different. In stage 1 the API change only added an optional field. In stage 2 it also named a real risk, the missing permission checks.
- With one run per arm, none of this shows which way is better in general.
