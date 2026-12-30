# Playbook format

A playbook is a named graph of stages: skills to run, custom prompts, and gates where the person decides. `/myspec:playbook run` walks it. `<plugin lib>/playbook-check.mjs` checks it with no model call.

## Files

| Where | Who writes it | Wins |
|---|---|---|
| `${aiDir}/playbooks/{name}.md` | the project (committed, shared with the team) | yes |
| `<plugin root>/playbooks/{name}.md` | shipped with myspec | when the project has no file of that name |

One file per playbook. The file name is the playbook name. The YAML frontmatter is the graph. The Markdown body is free text for the person and the runner: when to pick this playbook and what it is for.

## Format

```yaml
---
name: mockup-first
description: Requirements and mockups first, an autonomous build, then a live demo and review
start: requirements
nodes:
  - { id: requirements, skill: myspec:feature-requirements, args: "{feature}" }
  - { id: mockup, skill: myspec:feature-mockup, args: "{feature}" }
  - { id: mockups-ok, gate: "Are the mockups good enough to build from?" }
  - { id: build, chain: [myspec:feature-spec, myspec:feature-spec-review, myspec:feature-tech-spec, myspec:feature-tech-spec-review, myspec:feature-plan, myspec:feature-implement, myspec:feature-implement-review], args: "{feature}", autopilot: true }
  - { id: demo, prompt: "Start the app and walk the main journey from scenarios.md. List every difference from the spec." }
  - { id: demo-ok, gate: "Is the demo accepted?", options: [accept, fix] }
  - { id: fixes, prompt: "Fix the differences listed at the demo, one commit each." }
  - { id: review, skill: code-review }
  - { id: complete, skill: myspec:feature-complete, args: "{feature}" }
  - { id: done, end: "Merged" }
edges:
  - { from: requirements, to: mockup }
  - { from: mockup, to: mockups-ok }
  - { from: mockups-ok, to: build, when: "yes" }
  - { from: mockups-ok, to: mockup, when: "no" }
  - { from: build, to: demo }
  - { from: demo, to: demo-ok }
  - { from: demo-ok, to: review, when: accept }
  - { from: demo-ok, to: fixes, when: fix }
  - { from: fixes, to: demo, max: 3 }
  - { from: review, to: complete }
  - { from: complete, to: done }
---
Pick this when the look of the feature is unclear and the person wants to agree on screens before any spec work.
```

### Top-level keys

| Key | Required | Meaning |
|---|---|---|
| `name` | yes | the file name without `.md`: lowercase letters, digits and `-` |
| `description` | yes | one line, shown by `list` |
| `start` | yes | id of the first node |
| `nodes` | yes | list of nodes |
| `edges` | no | list of edges. A node with no edge out, other than an `end`, `gate` or `check`, goes to the next node in `nodes`, so a straight playbook needs none |

### Nodes

Every node has an `id` (lowercase letters, digits, `-`) and exactly one kind key:

| Kind key | Value | The runner |
|---|---|---|
| `skill` | a skill name: `myspec:feature-plan`, another plugin's `plugin:skill`, or a built-in like `code-review` | invokes the skill with the Skill tool, with `args` |
| `chain` | a list of skill names | invokes them in order, each with `args` |
| `prompt` | the text of a custom step | does what the text says, as one step |
| `gate` | the question | asks the person with one `AskUserQuestion`; the answer picks the edge |
| `check` | a command, such as the project's test command | runs it; exit 0 takes the edge `when: pass`, any other exit the edge `when: fail`. Use it to end a loop on evidence. Write the project's own command (the topology file's `commands` lists them) |
| `end` | the outcome, in a few words | ends the run |

Optional keys:

| Key | On | Meaning |
|---|---|---|
| `title` | any | short label for `show`; default the id |
| `args` | `skill`, `chain` | arguments; `{feature}` is replaced with the run's feature |
| `autopilot` | `skill`, `chain` | `true`: answer the skills' questions with their recommended option (`_shared/autopilot.md`); hard stops still stop |
| `options` | `gate` | the answers, 2 to 4; default `[yes, no]` |

A check loop that stops on evidence:

```yaml
  - { id: fix, prompt: "Fix the failing tests." }
  - { id: tests, check: "make test" }
  ...
  - { from: fix, to: tests }
  - { from: tests, to: review, when: pass }
  - { from: tests, to: fix, when: fail, max: 3, on_max: stop }
```

### Edges

| Key | Required | Meaning |
|---|---|---|
| `from`, `to` | yes | node ids |
| `when` | when the node has more than one edge | on a gate: one of its options. On another node: a condition in plain words ("the review has Critical findings"), or `else` for the edge taken when no other condition holds |
| `max` | no | the most times this edge may be taken in one run |
| `on_max` | no, only with `max` | what happens when the run would take the edge once more: `ask` (default) stops and asks the person; `stop` ends the run as stopped; `else` takes the node's `when: else` edge instead, which then follows its own `max` and `on_max` |

Quote `yes` and `no` (`"yes"`): YAML 1.1 tools read them as true and false.

## Rules (`playbook-check.mjs`)

| Rule | Check |
|---|---|
| P0 | the file parses; the top-level keys are present; `name` is lowercase letters, digits and `-`, and matches the file name; ids are unique and well formed; every node has exactly one kind key; `start`, `from` and `to` name a node; optional keys sit on the node kinds above; `max` is a whole number of 1 or more; `on_max` is `ask`, `stop` or `else`, sits next to `max`, and `else` only where the node has another `when: else` edge; a gate has 2 to 4 distinct options |
| P1 | every node is reachable from `start` |
| P2 | an `end` node is reachable from every node |
| P3 | an `end` node has no edges out; every other node has at least one, written or implicit |
| W3 | warning only: a node with no edge out goes on to the next node in the list, and that node is also another branch of the node before it. Add an edge if the branch should not run it |
| P4 | a gate has one edge per option: its edges name each option in `when` exactly once. A check has one edge `when: pass` and one `when: fail`. Another node with more than one edge out has `when` on each; its conditions are distinct and end with exactly one `when: else`, listed last |
| P5 | a node other than a gate with one edge out has no `when` |
| P6 | every loop passes a gate or an edge with `max`, so a run cannot loop forever without the person. A check is not a gate: a loop through one still needs `max` |
| P7 | every `myspec:` skill name names a skill the plugin ships; a bare name of a myspec skill needs its `myspec:` prefix. `myspec:playbook` is refused: a playbook cannot run another playbook. A skill with `disable-model-invocation: true` (`init`, `update` and others) is refused: only the person can start it. Use a `prompt` node that asks the person to type it |
| P8 | `args` of a node that runs `myspec:feature-complete` have no `--pr`: only the person approves a pull request, with `run … --pr` |
| W7 | warning only: a bare name that is neither a myspec skill, a known built-in (`code-review`, `simplify`, `security-review`), nor a skill in `.claude/skills/` of the playbook's project or your user skills cannot be checked. Names of other plugins (`plugin:skill`) are not checked |

Warnings go to stderr and do not change the exit code. Exit codes: 0 no findings, 3 findings, 2 a file it cannot read or parse, or a usage error. `--mermaid` prints the graph as a Mermaid flowchart instead, and `--json` prints the checked model; both exit 2 when the file does not parse and 3 with findings on stderr.
