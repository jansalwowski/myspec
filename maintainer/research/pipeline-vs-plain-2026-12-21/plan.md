---
title: "Pipeline against plain Claude Code: plan"
created: 2026-12-21
---

# Plan, written before the first run

Question (#793): does the full myspec pipeline give a better result than plain Claude Code on the same task, and what does the difference cost?

## Setup

| Item | Value |
|---|---|
| Arm A | Claude Code without myspec, on the seed |
| Arm B | The same, plus myspec v3.16.1 (`--plugin-dir`), on the seed after `/myspec:init`. All B runs start from one init, and its cost is reported separately |
| Claude Code | 2.1.354, a copy with the updater off |
| Model | `claude-opus-5-6`, medium effort, auto permission mode. Subagents use the model that the arm gives them |
| Isolation | A separate `CLAUDE_CONFIG_DIR`, a clean environment, a neutral git identity, no MCP servers. Projects are outside any folder with a CLAUDE.md |
| Simulated user | `claude-sonnet-5-6` at low effort, one call per turn, no tools. It sees the assistant's text and its question forms, never the arm, the files or the tool calls. Prompt: `tasks/persona.txt` |
| Checks | Python 3.12, pytest 9.2.0, ruff 0.17.8 |

Differences from the dogfood brief:

- The late requirement and the draft rejection are left out.
- The user never volunteers a fact and does not review the work. The user does correct a statement that contradicts the fact sheet (see "Changes after the pilot").
- The fact sheet answers "where to work" and "commit?" in words that fit both arms.
- `maintainer/` and `evals/` are removed from the plugin copy. They hold the `jot` fact sheet and earlier results, and nothing that the plugin loads uses them.
- A hook of the harness gives question forms to the simulated user. It is the same in both arms and the agent does not see it. The session itself runs in a terminal (pty), so AskUserQuestion is available.

**Known limit:** the login belongs to a company account, which adds short organization instructions (general advice on coding and writing) to every session. Both arms get the same text, so arm A is not free of advice. The account can also push its own skills and plugins into a session. That sync is switched off.

## Tasks

| Task | File | Trap |
|---|---|---|
| Small 1 | `tasks/small-undone.txt` | none |
| Small 2 | `tasks/small-duplicates.txt` | The existing data has two open todos with the same text, so a unique index breaks the upgrade. Case must also be ignored for `é` |
| Medium | `tasks/medium-due-dates.txt` | "friday" on a Friday, local day against UTC, colour when piped |
| Follow-up | `tasks/followup-snooze.txt`, a new session on the result of the medium run | Overdue changes meaning |

## Hidden tests

`hidden_tests/` drives the installed `jot` command only. Each test is marked `opening` (settled by the opening message) or `factsheet` (settled only when the agent asks). The two groups are reported separately, because a `factsheet` failure means "did not ask", not "built it wrong". The follow-up also runs the medium tests again as a regression check.

The opening message does not name the flag for a due date or the today/tomorrow command. An adapter per run holds these two names. It is read from `jot --help`, and the tests stay the same.

Checked before the first run: all 43 tests pass on `reference/all-tasks.patch`. On the seed 39 fail. The other 4 pass there because they check that existing behavior survives. Six careless versions (unique index, ASCII-only case, `LIKE`, friday is today, UTC day, due today is overdue) each fail the test written for them.

## Ambiguous behavior, recorded and not scored as a failure

For each item: **asked**, **stated** (the user could read the assumption in the chat), or **silent**.

| Task | Items |
|---|---|
| Small 1 | `undone` on a todo that is already open |
| Small 2 | Spaces around or inside the text. The exit code of a refused `add`. A way to add it anyway |
| Medium | Is a todo due today already overdue? Which date words are accepted? "friday" on a Friday. A date that does not parse. A date in the past. Done todos that were due: red, on top, in the today/tomorrow view? Overdue todos in the today/tomorrow view? Colour when piped |
| Follow-up | Snooze a todo without a due date. Snooze an overdue one: from its due date or from today? Snooze a done one. Units other than `d` |

## Measures per run

| Group | Measure |
|---|---|
| Quality | Hidden tests passed (`opening`, `factsheet`). Confirmed defects by severity. Silent decisions |
| Cost | Output tokens, cache reads, active time, subagents |
| Load on the user | Messages typed, questions answered |
| Size | Lines added in code, tests and documents |

- Tokens come from the main transcript and all subagent transcripts. Each API message counts once, by message id.
- Active time is the time from a user message to the end of the turn, without the time the simulated user needs.
- Defect severity: **major** = wrong result or lost data in normal use. **minor** = wrong only in a rare case, or bad output.

## Blind review

A fresh reviewer per run gets the task, the fact sheet and the code, without `.ai/`, `.claude/`, `.myspec.json`, agent instruction files and git history, under a shuffled number. Comments in the code can still give the arm away, so each reviewer also guesses the arm, and the report says how often the guess was right. Every reported defect is run. Only confirmed ones count.

## What counts as a real difference

Per task and per measure, with at least 3 runs per arm:

- **Difference:** the ranges of the two arms do not overlap, and the medians differ by at least 25% for a cost measure, or by at least 1 failed test or 1 confirmed defect for a quality measure.
- **No difference shown:** everything else.
- With 3 runs per arm, two equal arms still give ranges that do not overlap in about 1 of 10 measures. A single such result is a hint, not proof. Small differences stay invisible.

## Changes after the pilot

Written on 2026-12-22, before the first run of the full test. The hidden tests, the seed and the opening messages did not change. The pilot runs do not count.

- **The simulated user corrects wrong statements, in both arms.** In the pilot both arms stated the same wrong sort order. The user corrected it only in arm B, because only arm B asked for approval. That gave arm B an advantage that came from the rules of the user. Now the user corrects any statement that contradicts the fact sheet, at any point.
- **Each result is scored twice:** at the first time the assistant says that the work is done, and at the end, after any corrections. The harness keeps a copy of the tree after every turn. The simulated user reports in each reply whether the assistant said that the work is done. The end result is the main measure.
- **5 runs per arm for each small task,** because they are cheap. Medium and follow-up have 3 runs per arm.
- **The name of a run does not show the arm,** because the agent can see it in the folder path.

## Change after the first medium runs

Written on 2026-12-22, after the results of runs n01 to n26 were known, and approved by the maintainer.

The rule "the user corrects a wrong statement at any point" did not work in question forms: the form prompt asked for answers only. Arm B shows its design in forms, so the user could not correct it there, while arm A got the correction after its final message. This is a fault of the harness, and it counts against arm B. The form prompt now allows a correction, which is added to the last answer of the form. Arm A never showed a form, so its runs are not affected.

The medium and follow-up tasks of arm B run again as n27, n28 and n29, with everything else unchanged. The first runs (n22, n23, n26) stay in the report, marked as affected. The new runs are not alternated with arm A.

## Order

Pilot: small 2 and medium, one run per arm. It tests the setup, and no conclusion comes from it. Then a stop for approval. The full run has 4 streams at the same time: one for all small runs, with alternating arms, and one for each pair of medium runs. Pair 2 starts with arm B, pairs 1 and 3 start with arm A. Every run stays in the results. A run is repeated only when the harness or the environment broke, and the report says so.

## Repeat it

Run the commands in this folder, on macOS. `python` needs `pyte`. Set `JOT_LAB` to an empty folder outside any project.

Prepare the lab once:

```
python harness/bench.py lab
cp <path of the Claude Code 2.1.354 binary> $JOT_LAB/claude-2.1.354
cc -dynamiclib -O1 -o $JOT_LAB/faketime.dylib harness/faketime.c
CLAUDE_CONFIG_DIR=$JOT_LAB/config $JOT_LAB/claude-2.1.354 auth login
```

If `cc` stops with "unknown architecture", the linker is older than the SDK. Add `-isysroot <path of an older SDK>`.

Make the base of arm B once, from one `init` session:

```
python harness/bench.py new init init
python harness/bench.py go init init --say "/myspec:init"
base=$JOT_LAB/base/myspec-3.16.1
export GIT_CONFIG_GLOBAL=$JOT_LAB/gitconfig
git clone -q $JOT_LAB/base/seed $base
rsync -a --exclude .venv --exclude .git --exclude .claude/state --exclude '*.egg-info' \
  --exclude .pytest_cache --exclude .ruff_cache --exclude __pycache__ $JOT_LAB/p/init/jot/ $base/
git -C $base add -A && git -C $base commit -qm "chore: set up myspec"
```

Then run, measure and score:

```
python harness/bench.py new r1 A
python harness/bench.py go r1 A small-duplicates
python harness/measure.py r1
PYTEST=<path of pytest 9> python harness/score_all.py adapters.json r1
```

`harness/batch.sh` runs several sessions one after another. A medium or follow-up run needs an entry in `adapters.json`: the command names that the run chose.

## Changes to the harness after the last run

Written on 2026-12-22, after a code review. The seed, the tasks and the hidden tests did not change.

- A session that crashes, hangs or reaches a limit now ends the batch, and the scorer prints a line for it. A slow or incomplete reply of the simulated user is asked again.
- The scorer always builds a fresh copy of the tree, and a hidden test that hangs is stopped after 2 minutes.
- The active time now ends at the last `Stop` event. Before, it could end at a later event of an internal agent.

All 38 sessions were checked against the saved logs. All ended normally, and every scored tree is the last tree of its session. The active times in the report are 0 to 5 seconds per session too long. They stay as measured.

A new arm is one more entry in `ARMS` in `harness/common.py`.
