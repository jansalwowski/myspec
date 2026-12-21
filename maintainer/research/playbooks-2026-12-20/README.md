---
title: "Playbooks: user-defined workflows of myspec stages"
created: 2026-12-20
status: PoC built on feat/playbooks, v3.17.0-beta.5
---

# Playbooks: user-defined workflows of myspec stages

Concept for named, user-defined chains of myspec stages ("playbooks"). A playbook is defined as a graph, can be edited in a local UI, and can be extracted from a past chat. Constraint: no breaking change in 3.x. Breaking follow-ups go to the v4.0.0 milestone.

## 1. Problem

- The stage order exists only as prose: `framework-files/rules/workflow.md` (2 chains), `blueprints/workflow.md`, `website/lifecycle.md`, and a hand-written next-step menu in each skill (for example `skills/feature-plan/SKILL.md` Step 6, `skills/feature-implement/completion.md`).
- A user cannot save their own order, for example: requirement, mockups, autonomous spec to implement-review, live demo, fixes, code-review, merge.
- Nothing records which stage a run is in. Autopilot is not saved. Only `feature-implement` can resume.
- Some stages the user names are not skills: live demo (part of the probe gate), fixes, `/code-review` (built into Claude Code), merge (inside `feature-complete`).

## 2. Names already taken

| Name | Already used for |
|---|---|
| `workflow` | `workflows/*.js` (Workflow tool scripts), `rules/workflow.md`, `${aiDir}/workflow.md`, `orchestration.featureImplement: "workflow"` |
| `flow` | `${aiDir}/features/{f}/flow.yml`, the UI journey model checked by `lib/flow-check.mjs` |
| `playbook` | free |

Proposal: call the feature **playbook**. Reusing "workflow" would clash with 3 existing meanings.

## 3. Prior art (summary)

| Tool | Definition | Gates | What to borrow |
|---|---|---|---|
| Archon | YAML DAG: `prompt`/`command`, `depends_on`, `when`, `loop` (`max_iterations`), `wait: approval` | approval node | closest match; node vocabulary |
| BMAD v4/v6 | YAML sequence read by an orchestrator agent; status YAML | prose | proof that an LLM can run a YAML pipeline |
| Superpowers | Graphviz DOT inside SKILL.md | `<HARD-GATE>` prose | proof that an LLM follows a graph written as text |
| gh-aw | Markdown + YAML frontmatter | n/a | file shape: frontmatter for the machine, body for intent |
| MS Agent Framework | declarative YAML actions (`If`, `Question`, `RequestExternalInput`) | `Question` | gate semantics |
| LangGraph / Mastra | graph in code, `interrupt()` / `suspend()`, checkpoints | interrupt | run state as a checkpoint file |
| XState / n8n / Dify | JSON graphs with UI positions | event / node | nodes+edges model for the editor; keep layout out of the main file |
| Claude Code Workflow tool | JS script with `agent()` / `pipeline()` | none: no input mid-run | engine for autonomous segments only |

Process mining (pm4py, FlowScout, Agent Workflow Memory) needs many runs. For one chat, one LLM pass over the ordered skill calls and the user's approvals is enough.

Claude Code facts that shape the design:
- Transcript JSONL format is internal and "changes between versions". Do not depend on it.
- Hooks get `transcript_path`; a `PreToolUse` matcher on `Skill` and the `UserPromptExpansion` event can log skill runs live.
- A Workflow script cannot pause for a person, so gates must sit outside scripts. The repo rule agrees: a script "may only add a way to run a step, never hold a gate".

Second pass, about 60 tools (2026-12-21): [prior-art-2026-12-21.md](./prior-art-2026-12-21.md).

## 4. Decision: format

YAML frontmatter in a Markdown file. Nodes and edges are the source of truth. Mermaid is generated from them and never edited by hand. Mermaid as the source cannot hold prompts and conditions. XState JSON is hard to read and diff.

The format, with `mockup-first` as its example, is in `skills/playbook/references/format.md`. Shipped playbooks are in `playbooks/`.

Node kinds:

| Kind | Meaning |
|---|---|
| `skill` | run any skill: a myspec skill, another plugin's skill, or a built-in such as `code-review` |
| `chain` | a list of skills run in order; `autopilot: true` answers their menus with the recommended option |
| `prompt` | a custom prompt the agent runs as one step |
| `gate` | stop and ask the person (one `AskUserQuestion`); the answer picks the edge |
| `when` on an edge | a condition in plain words ("review has Critical findings") or a fact (`findings.critical > 0`); the last edge from a node with conditions is the `else` |
| `max` on a loop edge | loop limit; after it, stop and ask |
| `script` (later) | hand an autonomous segment to a `workflows/*.js` script; Claude Code only, never a gate |

## 5. Architecture

```mermaid
flowchart LR
  PB["${aiDir}/playbooks/*.md<br/>plugin playbooks/*.md"]:::new --> CHK[lib/playbook-check.mjs]:::new
  PB --> RUN["/myspec:playbook run"]:::new
  RUN --> SK[existing skills, unchanged]
  RUN --> ST[".claude/state/playbooks/{run}.json"]:::new
  ST --> RUN
  UI[Visual Buddy editor page]:::new <--> PB
  LOG[".claude/state/metrics/runs.jsonl (exists)"] --> EX["/myspec:playbook extract"]:::new
  CHAT[current conversation] --> EX
  EX --> PB
  classDef new fill:#d4f7d4,stroke:#2a2
```

Green = new. Everything else exists and does not change.

- **Files.** Project playbooks live in `${aiDir}/playbooks/{name}.md`. Shipped defaults live in the plugin's `playbooks/` folder: `new-feature` and `modification` (today's 2 chains from `rules/workflow.md`, written as graphs), plus 2 examples (`mockup-first`, `research-first`). A project file with the same name wins.
- **Runner.** One new skill, `/myspec:playbook`, with modes `run <name> [feature]`, `resume`, `list`, `show <name>`, `new`, `extract`, `check`. The agent is the interpreter. It reads the graph, invokes the node's skill with the Skill tool, and picks the next edge when the skill ends. When a skill shows its own next-step menu, the runner answers it with the playbook's next node, the same way `_shared/autopilot.md` answers with the recommended option. Skills keep their menus. A person who runs a skill without a playbook sees no change.
- **State.** `.claude/state/playbooks/{run-id}.json` holds the playbook name and hash, the feature, the current node, the visited nodes with results, gate answers and loop counters. A new subdirectory is additive (RELEASING.md). `resume` reads it. If the playbook file changed since the run started (hash), the runner asks before it goes on.
- **Checker.** `lib/playbook-check.mjs`, with no model call, built on the graph rules of `flow-check.mjs`: references resolve; every node is reachable from `start`; an end is reachable from every node; every loop has `max` or a gate; conditional edges end with an `else`; every `skill` name exists (only a warning for other plugins' skills). Exit codes as flow-check: 0, 2, 3.
- **Safety.** Autopilot hard stops (`_shared/autopilot.md`: Critical findings, failed probes, push/PR/merge/deploy) still win over a playbook. A playbook cannot skip a skill's own internal gates. The runner shows the `prompt` nodes to the person before the first run of a new or changed playbook.

## 6. UI editor

Visual Buddy already serves a full HTML document and has a two-way WebSocket (`submit` writes `state/answer.json`).

1. PoC: a read-only graph view generated from the YAML (Mermaid rendered in the page).
2. Next: an editor page in plain JS + SVG, with no build step and no CDN. The person adds and removes nodes, edits prompt and gate text, draws edges, and sets `when` and `max`. Save sends `type: submit` with the whole graph. The skill validates it with the checker and writes the YAML. Node positions go to an optional `layout:` key or a sidecar file, so the graph stays readable in diffs.

Step 1 needs no change to `lib/brainstorm-server/`. Step 2 may need a larger message size limit; check this before building.

## 7. Extract a playbook from a chat

`/myspec:playbook extract [--from current|last|<session-id>]`:

1. Sources, best first: the current conversation (the agent can read it); `.claude/state/metrics/runs.jsonl` (exists today: one record per skill run with `skill`, `trigger`, `feature`, `start`, `end`, written at session end by `lib/friction-scan`); the transcript JSONL only as a best-effort fallback.
2. Build the ordered list of stages: skill runs, plus free-form steps between them (prompts the person typed).
3. Generalize: drop feature names and file paths; turn the person's approvals into `gate` nodes; turn repeated pairs (demo, fix, demo) into a loop with `max`; turn a run of skills answered with "recommended" into one `chain` with `autopilot: true`.
4. Show the draft graph (Mermaid in a file, ASCII in the reply, or Visual Buddy), ask for a name, run the checker, write the file.

No new hook is needed for the PoC. A hook on `Skill` (PreToolUse) and on `UserPromptExpansion` would give a live trace. Add it later if `runs.jsonl` is not enough.

## 8. Non-breaking check

| Change | Breaking? | Why |
|---|---|---|
| New skill `playbook`, new plugin `playbooks/` folder, new `lib/playbook-check.mjs` | no | additive |
| New `${aiDir}/playbooks/` folder | no | created only when the person saves a playbook |
| New `.claude/state/playbooks/` | no | a new subdirectory is allowed (RELEASING.md) |
| Optional `.myspec.json` key, for example `playbooks.default` | no | absent means today's behaviour; needs a row in `docs/project-settings-design.md` |
| One added line in `_shared/autopilot.md`: "when a playbook run is active, take its next node" | no | active only when the person starts a playbook |
| Existing skills, menus, autopilot, `rules/workflow.md` | unchanged | |

Also needed in the same PR: an `examples/flows/` entry and `examples/skills/playbook.md` (rule "Examples track skills"), a `website/` page, and `scripts/lint-skills.mjs` siblings if they apply.

## 9. v4 candidates (breaking, for the v4.0.0 milestone)

- Generate `rules/workflow.md` "Feature Pipelines" and `website/lifecycle.md` from the shipped playbooks, so the order lives in one place.
- Replace each skill's hard-coded next-step menu with "ask the active playbook, else the default playbook". This changes what people see after each skill.
- Make autopilot a saved, resumable property of a playbook run instead of a word in the prompt.
- Rename `workflows/` (Workflow tool scripts) or `${aiDir}/workflow.md` to end the "workflow" name clash.

## 10. PoC scope (after approval)

1. Format, `lib/playbook-check.mjs`, tests (`TZ=UTC`).
2. `/myspec:playbook` with `list`, `show`, `check`, `run`, `resume`, and the state file.
3. 4 shipped playbooks: `new-feature`, `modification`, `mockup-first`, `research-first`.
4. `extract` from the current conversation and from `runs.jsonl`.
5. Read-only Visual Buddy view. The editor comes after the PoC has been tried.

PoC success: `mockup-first` runs end to end on a small feature with 2 gates and 1 loop; `resume` continues in a new session; `extract` on a session like this one produces a graph that passes the checker.

## 11. Decisions (2026-12-21)

The maintainer approved the concept and asked for an autonomous build, so the open questions were settled as follows:

1. Name: **playbook**.
2. Location: `${aiDir}/playbooks/` (project) and the plugin `playbooks/` (shipped); the project file wins. Personal playbooks in the user config dir are left for later.
3. Nodes and edges are lists of objects (`{ id, skill }`, `{ from, to, when, max }`), the same shape as `flow.yml`, so the checker can reuse its YAML parser and give each finding a path.
4. The PoC has a read-only Visual Buddy view; the editor comes after the PoC.
5. `/myspec:playbook` is `disable-model-invocation: true`: the model-invocable descriptions are at their 8,000-character cap (`scripts/lint-skills.mjs` DESC-TOTAL), so it runs only when the person types it. Making it model-invocable needs a description diet first.

## 12. Autonomy

Autonomy is a setting on a run or a node, not a separate concept. `autopilot: true` on a `skill` or `chain` node answers the skills' own menus with the recommended option (`_shared/autopilot.md`). Playbook `gate` nodes always stop for the person. The run state saves the setting, and a resume in a new session asks again before it turns autopilot back on (`_shared/autopilot.md`: autopilot never carries over from an earlier session). The shipped `autonomous-build` playbook is "go fully autonomous, then present it to me".

## 13. Delivery

One feature branch, `feat/playbooks`, with sub-PRs into it. Pre-releases are tagged `v3.17.0-beta.N` from it (RELEASING.md "Pre-releases", PR #761), then `-rc.N`, then one PR to `main`.

PoC built in #763 (format, checker, list/show/check/new, 5 shipped playbooks), #764 (run, resume, stop, run state), #765 (extract, Visual Buddy view) and #766 (docs), then tagged `v3.17.0-beta.1`. Smoke-tested headless: `list`, `show`, and a `run` of a 3-node playbook through a conditional edge to its end. Still open: a dogfood run of `mockup-first` on a real feature, the editor, and a description diet so `/myspec:playbook` can be model-invocable.

v3.17.0-beta.2 adds items 1 to 6 of [prior-art-2026-12-21.md](./prior-art-2026-12-21.md) section 3.2: `on_max`, `check` nodes and implicit next edges (#771), run notes and a deterministic end report (#772), and extract from several sessions with reasons (#773). Smoke-tested headless: a check loop that stops at its max, with the report printed as is.

v3.17.0-beta.3 fixes what a dogfood run of beta.2 found (#781). A fresh agent built a small app and drove 25 headless sessions through 10 scenarios. The main fixes: playbook files are exempt from the frontmatter hook, which had blocked every project playbook; notes can name their node; chains run every step; `autonomous-build` loops back from review findings; and extract keeps the skills a playbook ran. Two guards that stop headless runs went to `main`: #778 and #779.

v3.17.0-beta.4 fixes what a dogfood run of beta.3 found. Extract reads the run files in `.claude/state/playbooks/` and no longer guesses a playbook's nodes from the metrics windows, which overlap. The checker refuses a node whose skill only the person can start (`disable-model-invocation`), so a playbook cannot run another playbook. `modification` runs the reviews when the update leaves a doc in draft. `list` has a script (`playbook-check.mjs --list`). The workflow rule's modification pipeline has the same gap as `modification` had, so it went to `main` as an issue.

v3.17.0-beta.5 fixes what a short dogfood run of beta.4 found. An extract draft gives a chain `autopilot: true` only when the person typed nothing in any of its stages; before, a nested stage where the person approved the plan still joined an autopilot chain. Extract leaves out every myspec skill only the person can start (`init`, `update`), so a draft no longer fails its own P7. The agent adds `--any` only when the person asks. A passing check reports its `pass` line.
