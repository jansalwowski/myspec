---
title: "myspec over five changes in one project: plan and scoring rules"
created: 2027-01-01
---

# Plan, written before the first run

**Status:** approved on 2027-01-01 for stage 1. The requests, facts, tests and rules are fixed from here on. Stage 1 ran on the same day, and by its rule stage 2 does not start: see `results.md`, which also lists one test that changed after the start.

Question: when a project gets one change after another, each in a new session, do the documents of myspec pay for themselves? Both earlier comparisons stopped too early to answer this. `../pipeline-vs-plain-2026-12-21/` had 1 follow-up in a very small project. `../large-project-2026-12-23/` had 2 tasks that do not touch each other.

The documents can only help when a later change depends on an earlier decision that the code does not explain. So the five tasks change the same feature, and some hidden tests check decisions that the user gave in an earlier session and does not repeat.

## The chain

Project: paperless-ngx at `bfd5628dc`, the start commit of `markdown-notes` in the earlier comparison. Every task starts from the result of the task before it, in the same run. One task is one new session.

| # | Task | What it adds | Depends on |
|---|---|---|---|
| 1 | `markdown-notes` | `format` of a note | nothing. Request, facts and 13 hidden tests from the earlier comparison |
| 2 | `note-edit` | edit a note, `edited` | 1: an API call without `format` changes no format |
| 3 | `note-pin` | `pinned` | 2: only the author changes the text. Now others may pin, with the same call |
| 4 | `note-list` | one list of all notes | 1, 2, 3: every field of a note |
| 5 | `note-shared-edit` | everybody may edit, `edited_by` | replaces a rule of task 2, and must keep the rest |

Task 5 is there because documents can also do harm: an old rule in a document can win over the new request.

Tasks 2 to 5 are invented, because the project has no five merged changes that build on each other. The model cannot know a real solution for them.

## Four ways

| Arm | Setup | Start of each session |
|---|---|---|
| A, plain | no myspec | the request |
| N, one file | no myspec. The `AGENTS.md` of the project, which every arm has, gets one more section: "Before a change, read `docs/decisions.md`. After it, write down there what the user decided and why, in a few lines." | the request |
| R, routed | myspec v3.23.0 after `/myspec:init` | the request. myspec chooses the route |
| F, full | the same | `/myspec:feature-spec` for task 1, `/myspec:feature-update` for 2 to 5, then every stage up to `feature-complete` |

- **N** separates two questions. If N is as good as F, writing decisions down helps and the pipeline does not add to it.
- **R instead of a forced `feature-quick`:** tasks 2 and 5 change who may do what, and `feature-quick` hands such a task over. R is also what a user gets who only installs myspec.
- The memory of Claude Code stays on in all arms, because users have it. The report says what it saved and when a later session read it.
- Model, effort, permission mode, login, simulated user and blocked web access are the same as in the earlier comparison, and equal in all arms.
- After each session the harness commits what is left, so the next session starts from a clean project.

## The simulated user

The persona and the "every task" fact sheet are those of the earlier comparison. The user also has the fact sheets of the tasks before. When the assistant asks something that an earlier session settled, the user starts the answer with "I told you that before:" and gives it. In task 5 the sheet of task 5 wins over the one of task 2.

## Score 1: hidden tests

| File | Opening | Fact sheet | Carried | Code base | All |
|---|---|---|---|---|---|
| task 1, two files | 8 | 2 | 0 | 3 | 13 |
| `test_hidden_note_edit.py` | 3 | 3 | 2 | 3 | 11 |
| `test_hidden_note_pin.py` | 3 | 3 | 2 | 2 | 10 |
| `test_hidden_note_list.py` | 2 | 3 | 1 | 4 | 10 |
| `test_hidden_note_shared_edit.py` | 2 | 1 | 4 | 1 | 8 |

**Carried** is the new group and the main one: an earlier task settled it, and nobody says it again. The other groups mean the same as before.

After every task, the tests of all earlier tasks run again. This is the second main number, **broken later**: tests that passed after their own task and fail after a later one. From task 5 on, two tests do not count, because the user replaced their rule: `test_only_the_author_may_edit` and `test_pinning_does_not_open_the_text_to_others`.

Checked before the first run, with a reference solution for the back end of tasks 2 to 5:

| Version | Result |
|---|---|
| The reference after each task | all tests up to that task pass, except the two replaced ones after task 5 |
| The result of task 1 alone | 31 of the 39 new tests fail. The other 8 check that something is refused or unchanged |
| 16 careless versions, for example: search not updated, the format falls back to plain, pinning opens the text to others, the list shows hidden documents | each fails the test written for it |

Two tests were too weak in the first check and were corrected: the one for the permission to change a document, in three files, and the check of the history entry was repeated with a better careless version.

## Score 2: the rest

- **Nothing else broke:** the project's own test suites and code checks, as before. They run after every task.
- **Defects:** a fresh blind reviewer after tasks 1, 3 and 5, with the rules of the earlier comparison. Only confirmed defects count.
- **Documents against code**, arms N, R and F, after task 5: a reviewer lists every statement about notes in the documents that the code contradicts. Above all: does a document still say that only the author may edit?
- **Asked again:** questions about something that an earlier session settled. Counted from the "I told you that before" answers and checked by hand.
- **Cost:** price, output tokens, active time, questions and added lines, per task. The curve over the five tasks matters more than the sum.

## Stages and price

Prices are estimates from the earlier runs, in USD at API rates.

| Stage | Sessions | Estimate | Then |
|---|---|---|---|
| 1 | A and N, 10 | 25 to 45, with 6 reviews | stop, see the rule below |
| 2 | init, R and F, 11 | 180 to 430, with 6 reviews | stop, show the results, ask before any repeat |

**Rule after stage 1:** if A passes every Carried test and breaks nothing later, these tasks cannot show a benefit of documents. Then stage 2 does not start, and the tasks must become harder first. This costs about a tenth of finding it out at the end.

One session stops at 60 USD or 6 hours, without the wait for the usage limit. F can need more than one reset of the limit.

## Reading the result

- One chain per arm shows large effects and the real cost. It cannot show which arm is better in general, and the report will not say so.
- The five tasks of one chain are not five independent runs: a mistake in task 2 follows the run to task 5.
- What would speak **for** the full pipeline: F loses fewer Carried tests than A and N, or its cost per task falls over the chain.
- What would speak **against** it: N does as well as F, the cost of F stays flat, or the old rule survives in the documents after task 5.
- A run is repeated only when the harness or the environment broke. Requests, facts and rules do not change after the first run. A change that cannot be avoided is written here with its date and reason.

## Limits known before the start

- The hidden tests of tasks 2 to 5 use only the API. The web pages are judged by the reviewer and the project's own checks.
- Tasks 2 to 5, their facts and their tests have one author, who also maintains myspec. The tests are fixed before the first run for that reason.
- One feature in one project. Five changes are more than one, and still few.
- `test_hidden_note_edit.py` uses the search syntax `notes.note:<word>`, which the project has at the start commit.

## Harness

The scripts of `../large-project-2026-12-23/harness/` run the chain. Their old commands work as before.

```
python harness/bench.py lab                       # adds the base of arm N and the plugin v3.23.0
python harness/bench.py chain c1-A A              # five sessions, goes on where it stopped
python harness/measure.py c1-A                    # one line per session
python harness/score.py chain c1-A note-edit      # the end of one task, with the tests of all tasks so far
python harness/review.py note-pin end c1-A c1-N   # blind review of everything up to this task
```

| Part | Check before the first run, without a model | Result |
|---|---|---|
| Commit between two sessions | changes in the main checkout, and changes that only a linked worktree has | the next session starts from all of them |
| Start of A and N | the request typed in, not sent | correct |

Arms R and F are `R5` and `F5`. Before stage 2 they need a paid `/myspec:init` (`init5`), and `review.py` needs the questions about documents against code. In stage 1, only arm N has such a document, one short file, and a person compares it with the code.
