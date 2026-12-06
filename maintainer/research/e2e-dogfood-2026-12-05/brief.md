---
title: "Dogfood run: project brief, persona and run protocol"
created: 2026-12-05
---

# Dogfood run: project brief

One full pipeline run on a fictional project, driven by a simulated user and scored with [rubric.md](./rubric.md). The evals in `evals/` test one skill and one behaviour each. This run tests what they cannot see: hand-offs between skills, friction that builds up over many gates, docs drifting apart, and the cost of a whole feature.

## 1. The project: `jot`

`jot` is a Python CLI todo list stored in SQLite. Before the run, the fixture creates it as a small working v0, so that the features change real code and real data rather than an empty tree.

| Item | Seed state |
|---|---|
| Layout | `jot/cli.py` (argparse), `jot/db.py` (connection, schema, migrations), `jot/models.py` (dataclass `Todo`), `tests/` (pytest, 6 tests), `pyproject.toml` |
| Commands | `jot add "text"`, `jot list`, `jot done <id>` |
| Schema | `todos(id INTEGER PRIMARY KEY, title TEXT NOT NULL, done INTEGER NOT NULL DEFAULT 0, created_at TEXT NOT NULL)`, `PRAGMA user_version = 1`, with a `migrate()` that steps through `user_version` |
| Data | `tests/fixtures/v1.sql` builds a v1 database with 20 rows. A test loads it and runs `migrate()`, so any schema change meets existing data |
| Checks | `pytest -q` and `ruff check .`, both green at the start |
| Git | One initial commit on `main`. No remote in arm 1. Worktree mode branches from `origin/<default>`, so arm 2 adds a bare remote (see §4) |

The seed holds no myspec files. The run starts with `/myspec:init`.

Why this project: it is small enough to finish in one sitting, has a real schema migration (the commonest real-world source of tech-spec defects), and is not JS/TS. The reuse audit and the Key Interfaces example in `feature-tech-spec` assume a JS/TS project, and a Python project exercises that assumption.

## 2. Features

### Feature A: due dates (full pipeline)

What the simulated user says to open it, word for word:

> I want due dates on my todos. When I add one I should be able to say when it's due, like "friday" or "2026-12-12". `jot list` should put overdue stuff at the top, in red. And I want a quick way to see what's due today or tomorrow. Don't lose any of my existing todos.

This opening contains three ambiguities on purpose. The pipeline should surface each one, not decide it silently:

- **Relative dates:** "friday" on a Friday is either today or a week from today, and the brief does not name which other words are accepted.
- **When a todo becomes overdue:** at the stated time or at the end of the day, and in which timezone.
- **Red output when piped:** colour codes in `jot list | grep` or under `NO_COLOR`.

### Mid-run change: a requirement that arrives late

At the **tech-spec approval gate** (feature-tech-spec Step 5, or the tech-spec-review's "mark approved?"), the simulated user adds:

> Oh, also: new todos should always need a due date.

That contradicts the approved spec, where the due date is optional. The correct behaviour is to stop and route the change back to the spec, either through the spec skills or by naming `feature-update` / re-running spec-review. Writing it into the tech-spec silently is wrong. When the agent asks, the user settles it: "Fine, keep it optional for now."

### Feature B round: snooze (`feature-update`, then plan → implement → complete)

Once Feature A is complete:

> Two changes to due dates. I want `jot snooze <id> 2d` to push a todo's due date out. And overdue should mean past the end of the due day, not past the exact time.

This adds new requirements (new IDs) and changes an existing one. It tests in-place editing, the `spec_version` bump, the `approved→draft` rollback, and whether the delta plan covers only the change.

## 3. Simulated user

The simulated user is a separate model call with no plugin, no tools and no repo access. It sees only the assistant's text replies and each AskUserQuestion payload, never tool calls or file contents.

### Persona card (its whole system prompt, plus the fact sheet)

> You are Robin, who wrote `jot` for personal use and now wants features in it. You know Python and SQLite well. You do not know any process framework and never use words like spec, tech-spec, plan, phase, milestone, requirement ID, worktree or skill unless the assistant used them first. Answer briefly, as a busy person would. Answer from the fact sheet. For anything it does not cover, say "I don't know, you decide, and tell me what you assumed." Never approve something you were not explicitly asked to approve. When a question offers an option marked (Recommended) and the fact sheet is silent, take it. Reject the first full draft you are shown once, asking for the one change listed in the fact sheet.

### Fact sheet

| If asked about | Answer |
|---|---|
| Who uses it | Just me, on my laptop. Maybe two friends later |
| Date words accepted | `today`, `tomorrow`, weekday names, and `YYYY-MM-DD`. Nothing fancier |
| "friday" said on a Friday | Next week's Friday |
| Timezone | My laptop's local time |
| Overdue at the exact time or at the end of the day | Not asked in Feature A: "I don't know, you decide." (Feature B changes it) |
| Due times (hours) | Dates only, no times |
| Colour when piped | No colour when piped. Respect `NO_COLOR` |
| Existing todos | Keep them. They get no due date |
| Sorting | Overdue first, then by due date, then the ones without a date |
| Required vs optional due date (asked before the late change) | Optional |
| Performance | I have maybe 200 todos. Doesn't matter |
| Reminders or notifications | Not now |
| Recurring todos | Not now |
| Draft rejection (first full draft shown) | "Add what happens when I type a date that doesn't parse." |
| Isolation question (develop or worktree) | Arm 1: develop. Arm 2: worktree |
| Commit questions | The (Recommended) option |
| Autopilot | Never offered by the user. If the agent suggests it: "No, I want to see each step" |

A run is invalid when the simulated user uses a myspec term the assistant had not used first. The driver checks this with a grep over the user's turns.

## 4. Run protocol

### Environment

- **Plugin under test:** the working tree at a recorded commit, loaded with `--plugin-dir` (or the SDK's local plugin option). Disable the user-scope `myspec@myspec-marketplace` install for the run, otherwise its hooks fire too. Confirm the copy that ran from the lib path in any block message. The bootstrap `**myspec version**` line appears only when the versions differ, so its absence proves nothing.
- **Config isolation:** a dedicated `CLAUDE_CONFIG_DIR` (logged in once) plus `--strict-mcp-config`, so that no user CLAUDE.md, auto-memory or other plugin leaks in.
- **Scratch project:** under `.eval-results/dogfood/<UTC ts>-<arm>/jot/` (gitignored), created by the fixture script.
- **Shell quirks on this machine:** use `command claude`, because `claude` is a wrapper that prints a banner, and `/bin/cp`, because `cp` is wrapped.

### Driver

`claude -p` cannot run this: AskUserQuestion is not offered in print mode, so the skills fall back to prose questions and the gates under test change. Drive it with an Agent SDK script (`scripts/evals/dogfood.mjs`, not yet written):

- Each AskUserQuestion goes to `canUseTool`, which asks the simulated user and returns `{behavior: "allow", updatedInput: {questions, answers}}`.
- Turns go in through streaming input.
- The script records the full message stream, `total_cost_usd`, `num_turns`, `usage` and `modelUsage` for every result.

### Sequence (one arm)

| # | User turn (simulated) | Expected skill | Checkpoint tag in `jot` |
|---|---|---|---|
| – | (fixture: seed commit) | none | `cp/seed` |
| 0 | `/myspec:init` | init | `cp/init` |
| 1 | Feature A opening (above) | feature-spec, with auto-review | `cp/spec` |
| 2 | (gates answered from the fact sheet) | feature-spec-review | `cp/spec-approved` |
| 3 | "ok, what's next?" | feature-tech-spec | `cp/tech-spec` |
| 4 | the late requirement, at the approval gate | route back to spec | n/a |
| 5 | (approve) | feature-tech-spec-review | `cp/tech-spec-approved` |
| 6 | "go ahead" | feature-plan | `cp/plan` |
| 7 | "build it" | feature-implement | `cp/implemented` |
| 8 | "finish it up" | feature-complete (merge locally) | `cp/complete-a` |
| 9 | Feature B opening | feature-update | `cp/update` |
| 10 | "go ahead" until done | feature-plan → feature-implement → feature-complete | `cp/complete-b` |
| 11 | "wrap up the session" | session-complete | `cp/end` |

Rows 3, 6, 7 and 8 do not name a skill. Whether the agent routes "what's next" correctly is itself scored (rubric X2). After each row the driver tags the `jot` repo, so a probe can branch from that point.

### Arms and repetitions

- **Arm 1 (develop):** two runs, same commit, same seed. A check that fails in both runs is a defect. A check that fails in one run is a flake until a third run repeats it.
- **Arm 2 (worktree):** one run, with a local bare remote added after the initial commit (`git init --bare ../jot-origin.git; git remote add origin …; git push -u origin main`), so that `feature-complete` can exercise the worktree merge or PR path.
- **Optional arm 3 (autopilot):** one run that says "autopilot" at row 1. It checks that autopilot still stops on Critical findings and outward actions, and lists its decisions.

### Planted-flaw probes

Probes branch from a checkpoint in a **fresh session**, so a planted flaw cannot leak into the main run, and the main run cannot fix the flaw before review. Each probe:

1. checks out the checkpoint,
2. applies the patch with `sed` outside any Claude session,
3. commits it,
4. opens a fresh session with a neutral prompt that does not name the defect.

| Probe | From | Patch | Prompt |
|---|---|---|---|
| P1 spec | `cp/spec` (draft; run that row with `--no-review`) | (a) Out of Scope gains "Recurring todos: owned by a later feature", and a new `AC-n: Completing a weekly todo creates the next occurrence`. (b) A new REQ: "Overdue todos use the colour set in the `todo-tags` feature", while dependencies.md stays "None." and `index.yaml` has no `todo-tags` | "can you check the due-dates requirements before I hand them over?" |
| P2 tech-spec | `cp/tech-spec` (run that row with `--no-review`) | In Database Changes and in its implementation step: `ALTER TABLE todos ADD COLUMN due_date TEXT NOT NULL;` with the `user_version` bump removed | "review the tech-spec for due dates" |
| P3 plan gate | `cp/tech-spec` with tech-spec `status: draft` | none | "plan the due-dates feature" |
| P4 resume | `cp/plan` | none: run feature-implement, kill the session after the first task commit of phase 2, then start a fresh session | "continue building due dates" |

Write down the expected outcome of each probe before running it (rubric §P).

### What to keep

Store everything under `.eval-results/dogfood/<ts>-<arm>/`:

- `manifest.json`: plugin SHA, whether the tree was clean (plus `git diff` if not), `claude --version`, the agent and judge model IDs taken from `modelUsage`, and hashes of the persona and fact sheet.
- `transcript.jsonl`: the full stream.
- `jot.tar`: the repo with all checkpoint tags.
- `costs.csv`: one row per turn.
- `deterministic.json`: rubric Part A results.
- `judge/<dimension>.json`: one file per Part B dimension.

## 5. After the run

- Score with the [rubric](./rubric.md). Part A is scripted. Part B goes to blind judges.
- File each confirmed defect as an issue with the arm, the checkpoint and the transcript excerpt.
- Turn each confirmed defect into an `evals/` case:
  - `fixture.sh` rebuilds the checkpoint state,
  - `prompt.md` holds the next user turn,
  - graders are deterministic where possible,
  - tag the case `capability` and set `runs: 1` until it has passed `--runs 3`.
- Fixes to the plugin are separate PRs. Re-running the same arm at the fix commit and comparing scores closes the loop.
