---
title: "Do a context budget and a test-speed rule make feature-implement's subagents cheaper?"
created: 2027-01-02
---

# Do a context budget and a test-speed rule make feature-implement's subagents cheaper?

Most of a subagent's cost is the context it reads and writes again on every turn. Separately, one agent once wrote tests that took 15 to 20 minutes per run, and later agents copied the pattern. This page tests short prompt text against both problems.

**Decision:**

- `implementer-prompt.md` gets a section "Context Budget" and a paragraph "Test speed". The report now gives the time of the added tests.
- `phase-reviewer-prompt.md` gets one check for slow new tests.
- No context budget for the phase reviewer, and no "fewer turns" text: neither had a measurable gain.
- No old text was removed from either prompt.

## What fills an implementer's context

Counted over 153 real implementer transcripts on Sonnet 5.6. Showing and searching code (`cat`, `sed`, `grep`, Read) gives about 80% of the tool output. Output of test runs is about 4%, and `git diff`, `show` and `log` about 7%. So the text is mainly about reading ranges.

## Method

- **Repo:** a copy of Click 8.2.1 (`core.py` has 3,135 lines) plus two small modules made for this test.
- **Tasks:** `groups`, `sensitive` and `duration` each add one feature across several large files. `combo` is all three in one task. `stock` adds a CSV import next to tests whose fixture starts 60 processes for each test. `retry` adds a backoff helper next to tests that really sleep.
- **Runs:** the real prompt, filled in, run with `claude -p` on Sonnet 5.6, each in a fresh copy. No user settings, plugins or MCP servers.
- **Quality:** hidden tests for every requirement, and then the repo's full suite. The implementer may not run the full suite, so a failure there is one that the phase barrier would find.
- **Cost unit:** input 1, cache read 0.1, cache write 1.25, output 5, in thousands.

Arms: `base` is the old prompt. `range` is the context budget, `turns` asks for fewer and larger messages, `both` is the two together, `speed` is the test-speed text alone. `final` is the context budget and the test-speed text, with some old lines removed. `ship` is `final` with those lines put back, which is the text in the repo now.

## Implementer results

Median (range). "Hidden" and "Suite" count the runs in which every test passed.

| Task | Arm | Runs | Hidden | Suite | Cost | Peak context (k) | Time (s) |
|---|---|---|---|---|---|---|---|
| combo | base | 5 | 5 | 5 | 462 (420-512) | 146 (133-161) | 272 (240-277) |
| combo | final | 5 | 5 | 5 | 402 (365-429) | 120 (115-124) | 246 (233-261) |
| combo | ship | 5 | 5 | 5 | 406 (378-421) | 121 (120-124) | 249 (229-265) |
| sensitive | base | 5 | 5 | 5 | 243 (199-282) | 93 (84-103) | 128 (111-149) |
| sensitive | final | 5 | 5 | 5 | 213 (176-231) | 76 (70-78) | 125 (104-132) |
| sensitive | ship | 5 | 5 | 5 | 198 (172-243) | 71 (64-78) | 120 (103-249) |
| groups | base | 5 | 5 | 5 | 191 (182-215) | 73 (71-76) | 107 (106-112) |
| groups | final | 5 | 5 | 5 | 180 (170-211) | 65 (62-75) | 104 (102-113) |
| groups | ship | 5 | 5 | 5 | 181 (164-200) | 65 (61-69) | 109 (96-119) |
| duration | base | 40 | 40 | 37 | 186 (153-244) | 72 (59-88) | 100 (84-245) |
| duration | final | 20 | 20 | 16 | 167 (151-185) | 60 (56-62) | 95 (85-105) |
| duration | ship | 30 | 30 | 26 | 160 (141-205) | 59 (52-65) | 92 (84-230) |
| stock | base | 7 | 7 | 7 | 99 (88-207) | 38 (33-52) | 316 (208-1121) |
| stock | final | 5 | 5 | 5 | 88 (83-107) | 34 (32-35) | 94 (74-134) |
| stock | ship | 5 | 5 | 5 | 91 (78-93) | 33 (32-36) | 87 (66-92) |
| retry | base | 4 | 4 | 4 | 65 (60-70) | 31 (29-32) | 69 (55-86) |
| retry | final | 3 | 3 | 3 | 61 (58-62) | 29 (28-29) | 56 (55-59) |

- **Cost.** Within one task the cost ranges overlap or nearly touch, so one task alone does not prove a gain. Over the four large-file tasks, each with the same weight, `ship` costs 12% less than `base` and its peak context is 18% lower (permutation test within tasks, p < 0.001 for both). `final` gives 11% and 16%.
- **Time.** No measurable difference on the four large-file tasks.
- **Slow pattern.** In `stock`, all 7 base runs copied the slow fixture. The full suite then takes 95 to 189 s. With the test-speed text none of 14 runs did (`speed`, `final` and `ship`), and the suite takes 37 to 66 s, of which the old tests are about 37 s. Machine load differed between batches. In the last batch, with base and `final` side by side, the suite took 95 to 103 s against 37 to 44 s.
- **`retry`:** no run copied the sleeps, with or without the text, and there is no token saving.

### The suite failures on `duration`

All 11 suite failures in the table, and 4 more in the screening runs, are the same old test: `import click` must not load `decimal` or `fractions`. The implementer chose exact arithmetic for parsing. On this task the screening had 2 of 4 failures for `range`, 1 of 4 for `turns` and 0 of 4 for `both` (the fourth was `turns` on `combo`), so `duration` got more runs. The rule was written before the last 50 runs: drop the context budget if `final` and `ship` together fail more often than `base` with a one-sided p below 0.1.

The result is 8 of 50 (16%) against 3 of 40 (8%), p = 0.19. A higher rate is not shown, and it is not excluded. Reading less is not the visible cause: in the first 40 runs, 2 of 20 base runs and 1 of 20 `final` runs had seen the test at all. The phase barrier finds this failure, at the price of one fix round.

### Screening of the other arms, 4 runs per task

| Arm | combo | sensitive | groups | duration | Result |
|---|---|---|---|---|---|
| base (all runs) | 462 | 243 | 191 | 186 | |
| range | 404 | 181 | 191 | 162 | cheaper on 3 of 4 tasks, kept |
| turns | 420 | 219 | 198 | 166 | ranges overlap with base on all tasks, rejected |
| both | 402 | 187 | 174 | 156 | no clear gain over `range`, rejected |

## Phase reviewer results

Two cases, 5 runs per arm and case. The first is the `combo` diff (2,671 lines in the package) with 8 planted defects. The second is a `stock` diff from a base run, with 29 new tests that each start 60 processes.

| Arm | Planted defects reported | Slow fixture reported | Cost, case 1 | Cost, case 2 |
|---|---|---|---|---|
| base | 8 of 8 in every run | **0 of 5** | 218 (203-287) | 90 (77-103) |
| context budget and speed check | 8 of 8 in every run | 5 of 5 | 206 (177-215) | 82 (74-115) |
| speed check only (shipped) | 8 of 8 in every run | **5 of 5**, each Important | 250 (180-302) | 85 (73-93) |

- One planted defect was a test that sleeps 16.5 s and checks nothing useful. The base prompt finds it too. It misses a slow test that is otherwise good, which is the case that spreads.
- The cost ranges overlap in both cases, so the context budget has no measurable gain here. The reviewer prompt already told the reviewer to read the package once.

## Lines that were tried without

`final` removed five self-review questions (best work, clear names, clean code, built only what was requested, followed existing patterns), shortened "Before You Begin" and cut one sentence on stopping. Hidden tests passed in all 43 `final` runs. But hidden tests do not measure names or clean code, and the saving is about 700 characters of prompt. So the lines are back.

## Limits

- One Python library, one model. These runs had about 8 turns and a peak of 60k to 150k. Real implementers have a median of 28 turns and 219k. Reading has a larger share there, so the saving can be larger, but that was not measured.
- Hidden tests passed in every run of every arm. They show no loss, but they cannot rank the arms.
- The wording "stop and hand back when the task is far larger than described" was in the screening arms. No task was too large, so it was not tested and is not in the prompt.
- The saving from fewer and faster test runs in later sessions is not in the cost numbers.
- Not tested: Haiku and Opus implementers, the fix loop, the holistic reviewer.

## A mistake in the harness

The batch of final runs first waited for the screening batch with `pgrep -f <script>`. That pattern also matched the waiting shell itself, so the batch never started and nobody saw it for an hour. Wait for a line in a log file, and check after a minute that the first job runs.
