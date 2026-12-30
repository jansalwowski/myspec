# Playbooks

A playbook saves the order in which you like to work, so you do not have to steer the agent from stage to stage each time. It is a small graph in a Markdown file. It has skills to run, your own prompt steps, and gates where you decide. `/myspec:playbook` runs it, keeps its place between sessions, draws it, and can write one from a session you liked.

Playbooks are new in 3.21. Nothing changes for you until you run one: every skill works as before.

## Run one

```
/myspec:playbook run autonomous-build invoice-export
```

```mermaid
flowchart TD
  build[["build: spec → review → tech-spec → review → plan → implement → implement-review<br/>(autopilot)"]] --> present[/"present the result"/]
  present --> verdict{"How do you want to go on?"}
  verdict -- accept --> review["code-review"]
  verdict -- fix --> fixes[/"fix what you asked for"/]
  fixes -- "max 3" --> present
  verdict -- stop --> stopped(["left for you"])
  review --> complete["feature-complete"] --> done(["feature complete"])
```

The agent walks the graph one node at a time:

| Node | What the agent does |
|---|---|
| skill | runs the skill, for example `/myspec:feature-plan invoice-export` |
| chain | runs several skills in order |
| prompt | does what your text says, for example "start the app and walk the main journey" |
| gate | asks you one question; your answer picks the next node |
| check | runs a command, such as your tests; it passes or fails, and that picks the next node |
| end | reports what happened, one line per node |

While a playbook runs, it decides what comes next. A skill's own "what next?" question is skipped, and the playbook moves on. A skill's other questions are still asked.

## Autonomy

`autopilot: true` on a skill or chain means its questions are answered with the option the skill recommends. It is a setting on part of a playbook, not a separate mode:

- `run <name> --autopilot` turns it on for the whole run.
- A playbook that sets it on a node asks you once, at the start, whether to use it.
- A gate in the playbook is never answered for you.
- Autopilot still stops on Critical findings, failed checks, and before a push, PR or merge.
- `run <name> --pr` approves one thing in advance: pushing the feature branch and opening its pull request at the end. The run shows it in the end report. It still asks on the default branch or a protected branch, with uncommitted or unfinished work, and always before a merge. "Open a PR when done" in your request is not the flag. To take it back, tell the agent during the run.
- A doc review approves its doc only when no Critical or High finding is open. So a shipped loop that goes back to the update when a doc stays in draft reopens only for High or above. In your own playbook, write the floor you want in the edge's `when`, for example "the review has Critical or High findings".
- A new session does not keep autopilot on by itself: `resume` asks again.

## Shipped playbooks

| Name | Use it when |
|---|---|
| `new-feature` | the standard path: spec, reviews, tech spec, plan, implement, complete. When a review leaves its doc in draft, a gate asks whether to review it again or stop. |
| `modification` | you change a feature that already exists. Say "brainstorm first" to start with `brainstorm`. When the update leaves spec.md or tech-spec.md in draft, the reviews run before the plan, as nodes of their own. Under autopilot, the update always leaves the docs in draft, so the reviews always run. A wording-only change that you re-approve is committed and ends the run, with nothing to plan. A feature built with `feature-quick` gets its tech-spec.md written before the review |
| `mockup-first` | the look is unclear: requirements and mockups first, then an autonomous build, a live demo and fixes |
| `research-first` | the problem is clear and the answer is not: research decides between a new feature and a change |
| `autonomous-build` | "build it without asking, then show me" |
| `bugfix` | you fix a bug: a failing test, the cause, the fix, a code review. The docs are updated, and reviewed, only when the fix changes a requirement or a design decision. Start it with the feature the bug belongs to |
| `docs-after-code` | the code is already changed and the docs come after it: update, both reviews, a check of the docs against the code, then `feature-complete` when the feature has a plan with every task done |

`/myspec:playbook list` shows them, with your own playbooks and any open runs.

## Write your own

Your playbooks live in `${aiDir}/playbooks/`: the `playbooks` folder inside your docs folder, the `aiDir` set in `.myspec.json` (for example `.ai/playbooks/`). They are committed and shared with your team. A file with the same name as a shipped playbook replaces it for your project.

- `/myspec:playbook new my-way`: describe your order in your own words; the agent drafts the graph, shows it, and writes it.
- `/myspec:playbook extract current my-way`: at the end of a session you liked, the agent turns the way it went into a playbook. Repeats become loops. Decisions you changed become gates, and decisions where you always took the recommended option become autopilot candidates. You confirm each value it made generic, such as the feature name.
- `/myspec:playbook extract <session> <session> my-way`: the same from several ended sessions, which overfits less than one. Only sessions that completed a feature are used, and a step seen in only some of them is flagged.
- By hand: the format is in `skills/playbook/references/format.md`. `/myspec:playbook check my-way` checks it with no model call.

```yaml
---
name: fix-and-pr
description: Reproduce, find the cause, fix until the tests pass, review, then ask before opening a PR
start: reproduce
nodes:
  - { id: reproduce, prompt: "Write a failing test that shows the bug." }
  - { id: cause, skill: myspec:root-cause-debugging }
  - { id: fix, prompt: "Fix the cause." }
  - { id: tests, check: "make test" }
  - { id: review, skill: code-review }
  - { id: pr, gate: "Open the PR?", options: [open, hold] }
  - { id: open-pr, prompt: "Push the branch and open a PR for the fix." }
  - { id: opened, end: "PR opened" }
  - { id: held, end: "Kept local" }
edges:
  - { from: tests, to: review, when: pass }
  - { from: tests, to: fix, when: fail, max: 3, on_max: stop }
  - { from: pr, to: open-pr, when: open }
  - { from: pr, to: held, when: hold }
---
For bugs with a clear report.
```

Notes on this example:

- `make test` stands for your project's own test command.
- `reproduce`, `cause`, `fix`, `review` and `open-pr` have no edges: each goes on to the next node in the list.
- The loop from `tests` back to `fix` runs at most 3 times. `on_max: stop` ends the run when the tests still fail after that. The default, `ask`, asks you instead.
- The third value, `on_max: else`, takes the node's `when: else` edge. It works only on a node whose edges are conditions in words. A check's edges are `pass` and `fail`, and a gate's are its options, so neither can use it.

## See it

`/myspec:playbook show mockup-first` draws the graph in the terminal. With `--visual` it draws it in [Visual Buddy](visual-buddy.md): skills are solid boxes, chains are double, prompts are dashed, gates are rhombi, checks are hexagons, and ends are pills. During a run, the node the run is on is filled.

## Resume

The run state is saved after every node in `.claude/state/playbooks/` in your main checkout. It is git-ignored and shared by every worktree. In a new session:

```
/myspec:playbook resume
```

If you edited the playbook since the run started, the agent shows the change and asks before it goes on. Only the node the run is at is compared: if that node changed kind, or its chain got shorter, the run cannot go on and you start a new one.

## Headless runs

A run also works in `claude -p`, with some limits:

- A gate or a skill's question arrives as plain text at the end of the turn. Answer it with `claude -p --resume <session id> -- "<answer>"`.
- Allow the tools the run needs: `Skill`, `Bash(node:*)` for the run state, each check command as written, and the plugin's `lib/` scripts that the pipeline skills call. Without the `lib/` scripts, `feature-implement` stops at its first step.
- `show --visual` needs Visual Buddy's start script, so it does not work under a narrow tool list. Use `show` in the terminal.
- A long chain needs many turns. In a test, the 7-skill chain of `autonomous-build` used more than 40 turns.
- `list` uses a script in the plugin's `lib/`, so it needs no shell access to the plugin folder.
- A pause right after a step that left the tests red on purpose (a `reproduce` step) keeps myspec's verification stop gate red until the fix. That is expected.
- The work-isolation question cannot be answered in a headless run before the first edit. To work in the current checkout, start each command with the variable: `MYSPEC_ISOLATION=develop claude -p ...`. Set it on the command only. Never export it in a shell profile or in CI, because then no session asks. To work in a worktree, leave the variable out, answer `Worktree` when the agent asks, and allow the plugin's `lib/` scripts so the agent can record the answer.
- `feature-complete` merges with `git -c myspec.allowBranchOps=1 merge ...`, so the isolation guard lets the merge through.
- A `[demo]` probe that saves screenshots can come back BLOCKED under a narrow tool list. A blocked probe is a hard stop, also under autopilot: answer it with rerun, waive or stop.

## Limits

- A run starts when you type the command, or when your request names the playbook ("run modification for invoice-export"). You can also name one for several features and have a subagent run each. The agent never picks a playbook on its own: it only proposes one.
- The graph view is read-only. To change a playbook, edit the file, or ask the agent with `new`.
- `extract last` reads the skill runs recorded when a session ends. Steps you asked for in plain words (a demo, fixes) are only in `extract current`. `last` means the newest session that ran a skill worth a stage; the agent says when it passed over newer ones.
- From a session that ran a playbook, extract takes the skills the playbook ran from its run file in `.claude/state/playbooks/`. The playbook's prompts and gates are in that file too, and the agent reads it next to the draft. A run that you resumed in a later session counts as one example: name both sessions.
- A playbook cannot run another playbook, and a node cannot run a skill that only you can start (`disable-model-invocation`), such as `/myspec:update`. `check` refuses such a node; use a `prompt` node that asks you to type the command.
