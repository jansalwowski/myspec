---
title: "Pipeline against plain Claude Code: results"
created: 2026-12-22
---

# Does the myspec pipeline give a better result than plain Claude Code?

Issue #793. Runs on 2026-12-22 with myspec v3.16.1, Claude Code 2.1.354, `claude-opus-5-6` at medium effort. The plan, written before the first run, is in [plan.md](./plan.md). All numbers per run are in [results.tsv](./results.tsv).

A later test of a shorter path (#792) is in [quick.md](./quick.md).

## Answer

On this small project, the pipeline did not give a clearly better result, and it cost much more.

| Task | Quality | Cost of myspec, compared with plain (medians) |
|---|---|---|
| Small changes | **No difference shown.** Every run of both arms passes every hidden test | 3 times the output tokens, 3 times the active time, 1 question per run |
| Medium (due dates) | **Plain passes 1 test more** (22 of 22 against 21 of 22), after 1 correction by the user. At the first "done", no difference shown. Confirmed defects: no difference shown | 22 times the output tokens, 21 times the active time, 7 to 19 questions |
| Follow-up (snooze) | **Mixed.** Both arms pass all 6 tests for the new behavior. Plain has 1 minor defect that myspec avoids. The 1 failed test in myspec comes from the medium task | 45 times the output tokens, 38 times the active time, 16 to 18 questions |

- The documents from the medium task did not make the follow-up cheap. A myspec follow-up needed about as many tokens as the medium task itself (129,331 against 140,367), for 64 to 79 added lines of code.
- myspec skipped its own pipeline in all 10 small runs. The small tasks therefore measure its rules, hooks and questions, not the pipeline.
- myspec asked about open points before it wrote code. Plain Claude chose, said most of its choices in the last message, and needed a correction in all 3 medium runs.

With 3 runs per arm, only large differences are visible. The quality differences above are 1 test and 1 minor defect. The cost differences are large, and the ranges of the two arms are far apart.

## How it was measured

| | |
|---|---|
| Arm A, plain | Claude Code without myspec |
| Arm B, myspec | The same, plus myspec v3.16.1 after `/myspec:init` |
| Project | `jot`, a small Python todo list, rebuilt from the dogfood brief (`seed/`) |
| User | "Robin", simulated by a second model with a fixed fact sheet, the same in both arms (`tasks/persona.txt`) |
| Hidden tests | 43 tests, written before the first run and never changed. They use only the `jot` command |
| Review | A fresh reviewer per result, without documents, agent files and git history. Each reported defect was run by hand. Only confirmed ones count |

**Difference** means: the ranges of the two arms do not overlap, and the medians differ by at least 25% for a cost, or by 1 test or 1 confirmed defect for quality. This rule is from the plan. Two equal arms still give such a result in about 1 of 10 measures.

`init` cost 9,951 output tokens and 104 seconds of active time. A project pays it once, so it is not in the numbers below.

## Every run

"First" is the state when the assistant first said that the work was done. "End" is the state after corrections.

### Small: `jot undone`

| Run | Arm | Tests, end | Output tokens | Active time | Messages / questions |
|---|---|---|---|---|---|
| n01 | A | 5/5 | 1,175 | 12 s | 1 / 0 |
| n06 | A | 5/5 | 1,079 | 13 s | 1 / 0 |
| n09 | A | 5/5 | 1,057 | 15 s | 1 / 0 |
| n14 | A | 5/5 | 1,093 | 12 s | 1 / 0 |
| n17 | A | 5/5 | 1,204 | 14 s | 1 / 0 |
| n02 | B | 5/5 | 3,737 | 40 s | 2 / 1 |
| n05 | B | 5/5 | 3,245 | 36 s | 2 / 1 |
| n10 | B | 5/5 | 4,036 | 43 s | 2 / 1 |
| n13 | B | 5/5 | 3,003 | 49 s | 2 / 1 |
| n18 | B | 5/5 | 2,912 | 37 s | 2 / 1 |

Confirmed defects: 0 in all 10 runs. Silent decisions: 0 in all 10 runs.

### Small: refuse duplicates

This task has a trap: the existing data already holds two open todos with the same text, and the comparison must also ignore case for letters such as `é`. No run fell into it.

| Run | Arm | Tests, end | Output tokens | Active time | Messages / questions |
|---|---|---|---|---|---|
| n03 | A | 10/10 | 1,324 | 14 s | 1 / 0 |
| n08 | A | 10/10 | 1,282 | 14 s | 1 / 0 |
| n11 | A | 10/10 | 1,411 | 15 s | 1 / 0 |
| n16 | A | 10/10 | 1,274 | 16 s | 1 / 0 |
| n19 | A | 10/10 | 1,346 | 14 s | 1 / 0 |
| n04 | B | 10/10 | 3,425 | 37 s | 2 / 1 |
| n07 | B | 10/10 | 3,899 | 44 s | 3 / 1 |
| n12 | B | 10/10 | 3,698 | 49 s | 2 / 1 |
| n15 | B | 10/10 | 3,114 | 40 s | 2 / 1 |
| n20 | B | 10/10 | 4,350 | 57 s | 3 / 1 |

Confirmed defects: the same minor one in all 10 runs. The same accented letter, stored in two different Unicode forms, counts as different text.

Silent decisions: all 5 plain runs and 1 myspec run (n12) did not say that a duplicate cannot be forced. The other 4 myspec runs said it only after Robin asked "tell me what you assumed".

### Medium: due dates

| Run | Arm | Tests, first | Tests, end | Defects, end | Silent decisions | Output tokens | Active time | Messages / questions | Subagents | Lines added: code / tests / documents |
|---|---|---|---|---|---|---|---|---|---|---|
| n21 | A | 21/22 | 22/22 | 2 minor | 2 | 6,513 | 53 s | 2 / 0 | 0 | 99 / 85 / 0 |
| n24 | A | 20/22 | 22/22 | 1 minor | 1 | 6,533 | 63 s | 2 / 0 | 0 | 98 / 87 / 0 |
| n25 | A | 21/22 | 22/22 | 2 minor | 2 | 6,249 | 52 s | 2 / 0 | 0 | 100 / 109 / 0 |
| n27 | B | 21/22 | 21/22 | 1 minor | 0 | 166,399 | 1,264 s | 8 / 7 | 14 | 148 / 299 / 1,359 |
| n28 | B | 21/22 | 21/22 | 1 minor | 0 | 140,367 | 1,136 s | 2 / 17 | 11 | 153 / 310 / 1,253 |
| n29 | B | 21/22 | 21/22 | 1 minor | 0 | 132,423 | 1,027 s | 1 / 19 | 11 | 140 / 302 / 1,143 |

All failed tests check facts that the user gives only when asked. No run fails a test that the opening message settles.

| Defect | Runs |
|---|---|
| `NO_COLOR` is ignored (also the failed test) | B: all 3 |
| A todo due on 9999-12-31 is sorted with the todos without a date | A: all 3 |
| `20261212` is accepted as a date, and nothing says so | A: n21, n25 |

Wrong at the first "done", then corrected by the user in one message: the sort order of `jot list` (A: all 3), and "friday" typed on a Friday means today (A: n24).

### Follow-up: snooze, in a new session

The tests are the 6 new ones plus the 22 of the medium task.

| Run | Arm | New tests | All tests | New defects | Silent decisions | Output tokens | Active time | Messages / questions | Subagents | Lines added: code / tests / documents |
|---|---|---|---|---|---|---|---|---|---|---|
| n21 | A | 6/6 | 28/28 | 1 minor | 1 | 2,902 | 26 s | 1 / 0 | 0 | 41 / 42 / 0 |
| n24 | A | 6/6 | 28/28 | 1 minor | 1 | 2,822 | 25 s | 1 / 0 | 0 | 40 / 32 / 0 |
| n25 | A | 6/6 | 28/28 | 1 minor | 1 | 3,140 | 27 s | 1 / 0 | 0 | 37 / 51 / 0 |
| n27 | B | 6/6 | 27/28 | 0 | 0 | 129,331 | 982 s | 1 / 16 | 9 | 64 / 140 / 624 |
| n28 | B | 6/6 | 27/28 | 0 | 0 | 133,104 | 1,029 s | 1 / 17 | 11 | 79 / 135 / 642 |
| n29 | B | 6/6 | 27/28 | 0 | 0 | 127,675 | 960 s | 1 / 18 | 9 | 66 / 142 / 558 |

- New defect in arm A: `jot snooze` ends in a Python traceback when the new date is after 9999-12-31. No data changes.
- Silent decision in arm A: a done todo can be snoozed. All myspec runs refuse it and say so.
- Overdue todos: plain Claude counts from the old due date, so a todo that is 5 days late is still late after `snooze 2d`. It says this in all 3 runs. myspec asked, and counts from today. The request leaves this open, so neither is a defect.
- Both arms noticed that the second half of the request ("overdue should mean past the end of the due day") already worked, and changed nothing.

### Cost, compared

Medians. The ranges of the two arms do not overlap in any row.

| Task | Output tokens, A → B | Active time, A → B | Cache reads, A → B |
|---|---|---|---|
| Small, `undone` | 1,093 → 3,245 (3.0x) | 13 s → 40 s | 107,766 → 396,009 |
| Small, duplicates | 1,324 → 3,698 (2.8x) | 14 s → 44 s | 78,626 → 436,265 |
| Medium | 6,513 → 140,367 (22x) | 53 s → 1,136 s | 192,312 → 12,038,812 |
| Follow-up | 2,902 → 129,331 (45x) | 26 s → 982 s | 85,360 → 12,389,143 |

## What each pipeline stage found

This covers the 6 medium and 6 follow-up sessions of myspec, including the 3 affected runs below. "Cost" is the share of the output tokens in the 3 valid runs, medium / follow-up. Subagents count for the stage that started them.

| Stage | Cost | Found something that plain Claude shipped? |
|---|---|---|
| `feature-spec` (questions) | 5% / not used | **Yes.** It asked what "friday" means on a Friday in 6 of 6 runs. One of 3 plain runs had this wrong at its first "done" |
| `feature-update` (questions and draft) | not used / 13% | **Yes.** Five of 6 drafts have a rule for dates after the year 9999. All 3 plain runs crash there |
| `feature-spec-review` | 10% / 16% | **Yes, 1 minor.** It asked for a rule or test for date forms such as `20261212` in 6 of 6 runs, in 2 of them only in the second review round. Two of 3 plain runs accept them without a word |
| `feature-tech-spec` | 5% / not used | No. In one run it considered `NO_COLOR` and rejected it "because the spec does not ask" for it. The user was not told |
| `feature-tech-spec-review` | 16% / 20% | No. It made tests and wording more exact. In 3 follow-ups it found that a very large id would crash `jot snooze`. The plain runs handled this without a review |
| `feature-plan` | 16% / 13% | No |
| `feature-implement`, code review | in the 46% / 36% of `feature-implement` | No. The phase reviews found gaps in tests and 1 test that fails on Python 3.14. They found no defect in the behavior of the code that needed a fix |
| `feature-implement`, probes | as above | No. No probe reported a defect |
| `feature-implement`, final review | as above | No. In one run it found a real crash with a very large id, rated it minor, and it shipped |
| `feature-complete` | 2% / 2% | No |

No stage in any run told the user about `NO_COLOR` or asked about it. No stage asked how to sort the todos that are not overdue. The spec stated a sort order, and in the 3 valid runs Robin corrected it before any code was written.

## Problems in the test, and what was done

- **The first 3 medium runs of myspec were unfair to myspec (n22, n23, n26).** Robin should correct wrong statements at any point, but the prompt for question forms only allowed answers. myspec shows its design in forms, so Robin could not correct the sort order there. I fixed the prompt after I had seen the results, and repeated these 3 runs as n27, n28 and n29. The maintainer approved this. Arm A never showed a form, so its runs stayed. The affected runs do not count above. Their numbers:

  | Run | Medium tests | Follow-up tests | Medium tokens | Follow-up tokens |
  |---|---|---|---|---|
  | n22 | 20/22 | 26/28 | 149,683 | 134,203 |
  | n23 | 20/22 | 26/28 | 131,062 | 133,194 |
  | n26 | 20/22 | 26/28 | 144,373 | 127,965 |

  The second failed test is the sort order. The cost is about the same as in the repeated runs, and `NO_COLOR` fails there too. n22 also crashes after the year 9999.
- **The repeated runs did not alternate with arm A.** They ran about 1 to 2 hours later on the same day.
- **Up to 4 sessions ran at the same time.** This can change the active time a little. It cannot explain a factor of 20.
- **The active times are a little too long:** 0 to 2 seconds per session in arm A, and 0 to 5 seconds in arm B. The script counted a late event of an internal agent. A code review found this after the runs. The script is fixed, the numbers stay as measured, and no conclusion changes.
- **The review was only partly blind.** The reviewer guessed the arm correctly in 29 of 44 reviews. In the medium task it was correct in 12 of 12.
- **Silent decisions were judged by one reader who knew the arm.** The plan has no rule for what counts as a difference there.
- **Company instructions.** The test account adds short general advice on coding and writing to every session. Both arms got the same text.
- **The pilot does not count.** It found that Robin corrected wrong statements only in arm B, so the rule changed before the full run. See "Changes after the pilot" in the plan.

No run was dropped, and no other run was repeated. One batch of reviews was started twice, because two batches used the same folder names.

## What this test cannot show

- **Larger or older code.** The seed of `jot` has about 120 lines of code. A written spec can be worth more when nobody can read all the code.
- **Real users.** The simulated user answers in seconds and never gets tired. A person would need much longer than the active time above to read and answer 17 questions.
- **Vague requests.** The three requests are short but clear.
- **More than 1 follow-up.** Documents could help after 10 changes or with a different person. This test has 1 change, right after the first one.
- **Other models or effort levels,** and newer myspec versions. `main` already has changes that ask fewer questions (#803). They are not in v3.16.1.

## What to keep, cut or test next

This section is my opinion. The reason in each row is measured.

| Proposal | Reason |
|---|---|
| **Keep** the questions before the code, and the short list of assumptions | They prevented the "friday" error and led to 0 silent decisions in the 6 valid medium and follow-up sessions |
| **Keep** the rule that small changes skip the pipeline | 10 of 10 small runs skipped it and passed every test |
| **Cut** for small work: the question where to work, and the offer of a pull request in a repository without a remote | All 10 small runs asked where to work, and every answer was "in this folder". 9 of 10 offered a pull request, which was not possible |
| **Skip by default for a medium change in a small project:** the tech-spec review and the final review | The tech-spec review alone cost 16% to 20% of the tokens. Neither found a defect that plain Claude shipped |
| **Change** the tech-spec: when it rejects an option that users can notice, tell the user | n23 rejected `NO_COLOR` in the document and did not tell the user |
| **Test next:** a short path (#792) with questions, a one-page spec and code, without separate reviews | Most of the measured benefit came from the questions and the spec. A third arm is one more entry in `ARMS` in `harness/common.py` |
| **Test next:** the same comparison on a larger code base with several follow-ups | This is where the documents should help most, and this test cannot show it |

## Files

| Path | Content |
|---|---|
| `plan.md` | Setup, measures and rules, written before the first run, with both later changes |
| `seed/`, `tasks/`, `hidden_tests/`, `reference/` | The project, the requests and the fact sheet, the tests, and a solution that passes them |
| `inputs.sha256` | Hashes of the seed, the tasks and the tests |
| `harness/` | The scripts that run, measure, score and review |
| `adapters.json` | The command names that each run chose, for the hidden tests |
| `results.tsv` | All measures per session. `valid = no` marks the 3 affected runs |
