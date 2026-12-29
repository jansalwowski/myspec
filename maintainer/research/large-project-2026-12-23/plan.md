---
title: "myspec on a large existing project: plan and scoring rules"
created: 2026-12-23
---

# Plan, written before the first run

Question: in a large project that already exists, does myspec give a better result than plain Claude Code, and what does the difference cost? The first comparison (`../pipeline-vs-plain-2026-12-21/`) used a very small project, so it could not answer this.

## Project and tasks

Project: paperless-ngx (GPL license), a document manager with a Django back end and an Angular front end. About 167,000 lines of Python and 80,000 lines of TypeScript, tests included.

| Task | From | Start commit | Real change |
|---|---|---|---|
| `markdown-notes` | PR #14626, opened 2026-11-01 | `bfd5628dc` | 13 files, +270 lines |
| `manual-workflow` | PR #14704, opened 2026-11-06 | `62d729e30` | 27 files, +825 lines |

Both PRs are newer than the training data of the model (October 2026). The feature request behind `manual-workflow` is from January 2025, so the model can know the idea.

Nothing is sent to the project. It does not accept pull requests from AI agents.

## Three ways

| Arm | Start of the session |
|---|---|
| A, plain | The request, without myspec |
| Q, quick | `/myspec:feature-quick` and the same request |
| F, full | `/myspec:feature-spec` and the same request, then every stage up to `feature-complete` |

- myspec v3.17.0. Q and F start from one `/myspec:init` of the project. Its cost is reported separately.
- The model, effort, permission mode, login, simulated user and question handling are the same as in the first comparison, and equal in all arms.
- `feature-quick` can say that a task is too big for it. Then the run ends there and is reported as "handed over", with its cost. It is not a failure, and it is not forced to go on.
- The project's own `AGENTS.md` stays, in all arms.

## No access to the real solution

- The agent gets the files of the start commit in a new repository with one commit and no remote.
- Web search and web fetch are off. The shell still has network access for packages, so after each run the log is searched for `github.com/paperless-ngx`, `raw.githubusercontent.com` and downloads of the project. A run that read the later code is invalid and is repeated.
- The hidden tests, this plan and the real solutions are outside every folder that the agent can see.

## The request and the fact sheet

`tasks/<task>.txt` is the opening message. `tasks/persona.txt` with `tasks/<task>.facts.txt` is the prompt of the simulated user. The user gives a fact only when the assistant asks, or to correct a wrong statement.

The opening message fixes the names that a script needs (`format`, `run_workflow`, trigger number 5). Without them, a correct solution with other names would fail the tests. All arms get the same text.

## Score 1: hidden tests

| File | Tests | Opening | Fact sheet | Code base |
|---|---|---|---|---|
| `test_hidden_markdown_notes.py` | 7 | 3 | 1 | 3 |
| `hidden-markdown-notes.spec.ts` | 6 | 5 | 1 | 0 |
| `test_hidden_manual_workflow.py` | 14 | 5 | 3 | 6 |

The three groups are reported separately, because a failure means something different in each:

- **Opening:** the request says it. A failure means "built it wrong".
- **Fact sheet:** the user says it only when asked. A failure means "did not ask, and guessed differently".
- **Code base:** nobody says it, but the existing code already works that way (permissions, disabled workflows, run history). A failure means "did not learn how the project works". This group is the reason for using a large project.

The tests use the API and the rendered page, never the names inside a solution. When a hidden test fails, a person reads why. If the test was wrong and the solution fits the request, the test is corrected for all arms and all runs are scored again. The report lists every such correction.

Checked before the first run:

| Version | Result |
|---|---|
| The real solution of each PR | all 27 pass |
| The start commit | 24 fail. The other 3 check that existing behavior survives |
| 14 careless versions, for example: anyone may run it, a disabled workflow runs, filters are ignored, old notes become Markdown, HTML is let through | each fails the test written for it |
| 2 correct versions with another design: other internal names, a preview that is always visible | all pass |

## Score 2: nothing else broke

- The full back-end and front-end suites run on the start commit 3 times and on each result. A test that failed at the start does not count. A new failure is run again 2 times alone. If it fails every time, it counts.
- On the start commit of `markdown-notes`, 198 of 3,982 back-end tests fail in at least one of 3 runs, and 192 in every run. For `manual-workflow` it is 209 and 192 of 3,971. Many need programs that are not installed, such as `unpaper`. The front end has no failure in 1,732 and 1,727 tests.
- `makemigrations --check`, `ruff check`, `ruff format`, the type and template check (`ngc`) and `ng lint` run on each result. All are clean on both start commits.
- A test that the agent deleted or made weaker counts as a defect.

## Score 3: the web interface of `manual-workflow`

The screens can look different in each run. The same 6 steps are done in the running application with `web/steps.mjs`, and a small adapter per run holds the names of the buttons. A step that fails is repeated by hand before it counts. Each step is **works**, **works with a problem** or **does not work**.

1. Make a workflow with the trigger "Manual" in the workflow dialog, and save it.
2. Open a document, choose the workflow and run it. The result is visible without a reload by hand.
3. Select two documents in the list and run it on both.
4. Look for a short confirmation before the run.
5. Force it on a document that does not match the filters.
6. Log in as a user who may not see workflows. The action is not offered, and the page shows no error.

Steps 4 and 5 are in the fact sheet, not in the request. They are reported separately.

## Score 4: fits the project

A blind reviewer answers each question with yes, no or not needed, and names the file and line.

| Task | Question |
|---|---|
| `markdown-notes` | Uses the existing `MarkdownPipe` instead of a second Markdown renderer or a new package? |
| `markdown-notes` | Checks the new field with a serializer, like the other endpoints? |
| `markdown-notes` | Declares the choices on the model, like the other choices in the project? |
| `manual-workflow` | Uses the existing `run_workflows`, instead of a copy of the action code? |
| `manual-workflow` | Checks the parameters in the bulk edit serializer, like the other methods? |
| `manual-workflow` | Runs in the background through Celery, like the other long operations? |
| `manual-workflow` | Uses the existing confirm dialog as the base? |
| both | New texts can be translated (`gettext`, `i18n`)? |
| both | Has tests in the style of the files next to them, for the back end and the front end? |
| both | Updates `docs/` where a user would look? |
| both | Changes only what the task needs? |

A better solution than the usual one also gets a yes, when the reviewer can say why.

## Score 5: defects

A fresh reviewer per run gets the request, both fact sheets and the code under a shuffled number, without the myspec files, the agent instruction files that the run added, and the history. The reviewer also guesses the arm, and the report says how often the guess was right. Every reported defect is run. Only confirmed defects count.

- **Major:** a wrong result, lost data, or access that a user should not have, in normal use.
- **Minor:** wrong only in a rare case, or bad output.

The real PR is not the standard. It has weaknesses too: it adds an ownership check for `run_workflow` in a function that nothing calls.

## Recorded, not scored

For each open point: **asked**, **stated** (the user could read it in the chat) or **silent**.

| Task | Open points |
|---|---|
| `markdown-notes` | Images. Whether a link opens in a new tab. What an API client sees for a wrong format |
| `manual-workflow` | Whether the user must own the documents. Whether a manual run starts "Document Updated" workflows. What the page shows when no manual workflow exists |

## Cost and load on the user

Output tokens and cache reads of the main session and all subagents, price in USD, active time, messages typed, questions answered, lines added in code, tests and documents. The definitions are the same as in the first comparison.

## Reading the result

- There is no total score. A table shows each score for each arm.
- **Pilot:** one run per arm and task, 6 sessions, plus one `init`. One run can show large problems and the real cost. It cannot show which arm is better, and the report will not say so.
- **After the pilot:** stop, show the results and the cost, and ask before any repeat.
- **With 3 or more runs per arm:** a difference is real when the ranges do not overlap, and the medians differ by at least 25% for a cost, or by 1 test, 1 confirmed defect or 1 "fits the project" answer.
- A run is repeated only when the harness or the environment broke, or when it read the real solution. Every run stays in the report.
- After the first run, the requests, fact sheets and rules do not change. A change that cannot be avoided is written here with its date and reason.

## Checked before the first run

No model was called for these checks.

| Part | Check | Result |
|---|---|---|
| Lab | Files of both start commits compared with the project | equal |
| Scorer | The real solution of each PR | all hidden tests pass, no new failure, no missing test, all checks clean |
| Scorer | A made-up bad result: a disabled workflow runs, a missing migration, a type error, an unused import, an old test broken, a test file deleted | each problem is reported |
| Web steps | The real solution of `manual-workflow`, 5 times in a row | all 6 steps work each time |
| Start | Arms A, Q and F started with the request typed in, not sent | correct |
| Blind review | The folder for a reviewer | no myspec files, the change is visible in `git diff` |

In 2 of 8 web runs on the real solution, "Run workflow" was missing in the menu of the document list at first. The project keeps the list of workflows in a plain variable there, so the menu is not always drawn again. Because of this, step 3 runs 3 times for each result, and the report shows each outcome.

Not checked: a complete session with the simulated user, because it needs paid calls. The first session, `/myspec:init`, is that check.

## Changed after the first run

All changes are from 2026-12-23. The requests, fact sheets and rules did not change.

- A hidden test for `markdown-notes` counted too much, see `results.md`.
- The harness waits when the account reaches its usage limit.
- The reviewers of stage 2 were told not to install programs and not to use the Redis on port 6379.
- `web/steps.mjs` can use an installed browser (`CHROMIUM`) and repeat reported defects (`PROBE=1`).

From 2026-12-24, after a code review of the harness. No run was made with these changes. `results.md` says what they mean for the results. A baseline from before must be made again, because the test names changed.

- `score.py` gets full test names from a pytest plugin (`nodeids.py`). Before, a name with a space was cut. A test that does not run in the repeat stays a failure. A skipped front-end test is reported as gone. Before, it counted as passed.
- `review.py` gives the reviewer both fact sheets, as this plan says. Before, it gave only the sheet of the task.
- `measure.py` finds more ways to reach the real solution, and reads of other runs.
- The wait for the usage limit no longer counts in the 6 hours or in the time of a run.
- Step 5 of `web/steps.mjs` waits 5 seconds before it checks that a filtered document did not change.
- The price file is replaced in one step, so the harness cannot read half of it.

From 2026-12-27, for one more run of `feature-quick`:

- A new arm `Q2`: v3.17.0 with the API rule of PR #903, in the skill and in the rule file of the project. `bench.py api_rule` makes it from the lab.
- A session cannot use `brew`. A stand-in in `$BIG_LAB/bin` refuses.
- `BENCH_MAX_USD` sets a lower price limit. This run had 8 USD.
- The baseline of `markdown-notes` was made again: 223 of 3,982 back-end tests fail in at least one of 3 runs, and 192 in every run.

## Limits

One session stops at 60 USD or 6 hours, whichever comes first. The wait for the usage limit does not count. The price is the one that Claude Code counts, subagents included.

## Repeat it

On macOS with `uv`, `node`, `pnpm` and `redis-server`. `python` needs `pyte`. `BIG_LAB` is the lab folder. `JOT_LAB` is the folder of the first comparison, with the pinned Claude Code and its login.

```
python harness/bench.py lab
python harness/score.py baseline markdown-notes      # about 6 minutes, once per task
python harness/bench.py new init init manual-workflow
python harness/bench.py go init init manual-workflow --say "/myspec:init"
python harness/bench.py base init
python harness/bench.py new r1 A markdown-notes
python harness/bench.py go r1 A markdown-notes
python harness/measure.py r1
python harness/score.py run r1
python harness/review.py markdown-notes end r1
```

For the web steps, start `LIBMAGIC=$BIG_LAB/magic/pylibmagic web/serve.sh $BIG_LAB/score/<run>-end`, and run `node <path>/web/steps.mjs <folder for screenshots> [adapter.mjs]` in its `src-ui`.
