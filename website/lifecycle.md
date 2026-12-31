# The feature lifecycle

Every feature in myspec moves through the same stages. Each stage is a skill, each produces a document in `${aiDir}/features/<feature>/`, and each ends at a gate where you approve or send it back. This page maps the stages, the side paths, and what runs in the background.

## The main path

```mermaid
flowchart TB
    S["<b>feature-spec</b><br/>spec.md · what & why"] --> SR{{"spec review"}}
    SR -- approved --> T["<b>feature-tech-spec</b><br/>tech-spec.md · how"]
    T --> TR{{"tech-spec review"}}
    TR -- approved --> P["<b>feature-plan</b><br/>implementation-plan.md"]
    P -- you approve --> I["<b>feature-implement</b><br/>code + tests, milestone checkpoints"]
    I --> IR{{"implement review"}}
    IR --> C["<b>feature-complete</b><br/>plan archived, branch merged"]
    SR -. changes .-> S
    TR -. changes .-> T
```

| Stage | Skill | Writes | Gate |
|-------|-------|--------|------|
| Specify | `/myspec:feature-spec` | `spec.md`, `dependencies.md`, manifest entry | Your answers to its questions |
| Review the spec | `/myspec:feature-spec-review` | Findings; spec `status: approved` | No Critical or High findings, and your confirmation |
| Design | `/myspec:feature-tech-spec` | `tech-spec.md` | Your approval of the draft |
| Review the design | `/myspec:feature-tech-spec-review` | Findings; tech spec `status: approved` | Same as the spec review |
| Plan | `/myspec:feature-plan` | `implementation-plan.md` | Your approval of the plan |
| Implement | `/myspec:feature-implement` | Code, tests, per-phase reviews | Each milestone checkpoint |
| Check conformance | `/myspec:feature-implement-review` | `conformance-report.md` | You route each finding |
| Complete | `/myspec:feature-complete` | Archived plan, `CHANGELOG.md` entry | Merge or PR confirmation |

Reviews run in a fresh subagent that gets only the file paths, so the reviewer has not seen the conversation that produced the document. For bugs in the diff itself, use Claude Code's built-in `/code-review` before completing.

## Two kinds of status

myspec tracks two things, and keeps them apart.

**Document status** sits in each document's frontmatter and says whether you can trust it: `draft` → `approved` (set by a review) → `deprecated`. Changing an approved feature with `feature-update` puts it back to `draft`, unless its plan is still active: then one approval covers the spec, the tech spec and the plan.

**Feature status** sits in `${aiDir}/features/index.yaml` and says how far the work has got:

```mermaid
stateDiagram-v2
    direction LR
    planned --> draft: feature-spec / feature-requirements / idea-process
    draft --> in_progress: feature-implement starts
    in_progress --> complete: feature-complete
    complete --> deprecated: by hand
```

Progress comes only from the checkboxes in `implementation-plan.md`, never from reading the code.

## Side paths

Not every feature starts at a blank spec or follows the straight line.

| Situation | Path |
|-----------|------|
| Just an idea, not ready to spec | `brainstorm` → `idea-intake` (queues and prioritizes it) → `idea-process` (turns it into a spec) |
| Code exists, no docs | `feature-discover` writes `discovery.md`, and optionally the spec and tech spec, from the code |
| Feature too big for one tech spec | `feature-decompose` splits it into sub-features, each with its own lifecycle |
| Rough requirements, layout still open | `feature-requirements` writes a brief (`spec.md` with `stage: brief`) → `feature-mockup` → `feature-spec` completes the same file. See [Design-first feature](examples/flows/design-first-feature.md) |
| UI-heavy feature | `feature-mockup` → `feature-mockup-review` between the spec and the tech spec, to check the spec visually |
| Multi-step flow: wizard, multi-stage form, approval | `feature-spec {feature} flow` writes `flow.yml` → `feature-mockup --flow` builds one screen per step, checked by `lib/flow-check.mjs` |
| Spec may clash with another feature | `cross-spec-validation` after the spec is approved |
| Changing a shipped feature | `feature-update` edits the spec and tech spec in place → `feature-spec-review` → `feature-tech-spec-review` (skipped for a small update you re-approve) → `feature-plan` → `feature-implement` → `feature-complete` |
| Scope changes while the plan is running | `feature-update` updates the spec, the tech spec and the plan together, with one approval. Finished tasks stay finished, and the ones the change touches get a rework task → `feature-implement` continues |
| Docs drifted from the code | `feature-spec-sync` updates the docs; `feature-verify` audits one feature |
| Medium change: one capability, one session, low risk | `feature-quick`: a few questions, a one-page spec, one approval, then tests and code in the same session. See [Medium changes](#medium-changes) |
| Bug fix or small change | No pipeline. Ask for the change; the hooks still apply. See [Bug fixes and small changes](#bug-fixes-and-small-changes) |
| Your own order of stages, every time | Save it as a [playbook](playbooks.md) and run it with `/myspec:playbook run` |

When you ask for a change, the agent names the route in one line and starts its first skill at once. It does not ask you to confirm the route, but you can overrule it at any time. The skill asks its own questions before it changes code or an approved spec.

## Medium changes

`feature-quick` is for a change that has a few open decisions but does not need a design document. It fits when all of these are true:

- It is one capability, and one session can finish it.
- It does not touch login, permissions or payments.
- An API that others use only gains an optional field or parameter on an endpoint that exists, and every existing call works as before.
- A schema change only adds something. No stored data is changed or deleted.

The agent reads the code, asks you at most 4 questions, and writes a one-page `spec.md`. Then it asks for one approval. That question lists what the change will do, what the agent decided without asking, and what is left out. After your yes it writes the tests and the code in the same session, without a tech spec, a plan or subagents. The spec gets `route: quick` in its frontmatter, so the audits do not ask for a tech spec.

In our own [comparison](https://github.com/jansalwowski/myspec/blob/main/maintainer/research/pipeline-vs-plain-2026-12-21/quick.md) on one small project, this route used 2.5 times the output tokens of plain Claude Code. The full pipeline used 22 times. When the change grows past these limits, the agent stops and offers the full pipeline, which continues from the same spec.

## Bug fixes and small changes

Both skip the pipeline. The agent says in one line why it chose this route, and you can overrule it.

A **bug fix** restores the intended behavior. It skips the pipeline in every area, payments included, and gets a regression test. A fix that changes the intended behavior, a schema or an external contract is not a bug fix in this sense.

A **small change** is made directly, with a test when behavior changes. The agent tries the smallest and largest input and every state an item can be in, and ends by naming each visible choice you did not make. A change is small only when all of these are true:

- At most one open decision that you would want to make.
- Nothing risky: login or permissions, payments, stored data, a public API or another external contract, a new dependency.
- About 5 files and 100 lines at most.

When the agent is unsure, it takes a longer route. If the change alters what a feature's spec says, the agent updates those lines and adds a `CHANGELOG.md` row. If the change grows past these limits, the agent stops, says what grew, and offers the next route. When you accept, it commits the work so far on the branch, and the next stage treats that code as existing work to review. Autopilot follows the same rule.

## What runs in the background

These hooks run from the plugin on every session, whichever skill you are in.

- **Work isolation.** Before the first source edit, you choose to develop in this checkout or in a worktree. The hooks block edits until you choose.
- **Stop gate.** When the agent has written code, it cannot finish its turn while your verification commands fail. You configure these in `.claude/verification.json`.
- **Frontmatter validation.** Every document under `${aiDir}/` keeps valid YAML frontmatter, so the manifest and the status checks can read it.
- **Session tracking and memory.** Each code session keeps a log. `/myspec:session-complete` archives it and proposes memories, such as procedures, facts and past incidents, that later sessions find with `memory-lookup` and `memory-preflight`.

## Fewer stops: autopilot

The pipeline asks for your approval a dozen times before any code exists, and you usually pick the recommended option. Say "autopilot" or pass `--autopilot`, and the review, validation, plan and implement gates take the recommended option and print each choice. Autopilot still stops on Critical findings, failing checkpoint probes, and anything outward-facing: push, PR, merge or deploy.

A headless run (`claude -p`) cannot ask you for permission, so a `[demo]` probe comes back BLOCKED when its tools are not allowed in advance. Allow these tools:

- `Agent`, so the run can start the probe executor.
- The Target's serve command and each probe command, as the plan writes them.
- `lsof`, `ps`, `kill`, `curl`, `cp` and `mv`, for the demo's processes, its screenshots and stopping it later.
- A browser tool that sets the viewport and runs JavaScript, such as a Playwright MCP server, with its tools allowed.

The probe saves its files in the main checkout, under `.myspec/probes/`. That folder ignores itself in git. When the run starts in a linked worktree, add the main checkout with `--add-dir <main checkout>`: otherwise a write there needs approval. A served demo keeps running after the run ends. The next `/myspec:feature-implement` session for that feature stops it. After the last milestone, stop the processes listed in its `demo.pids` yourself.

## See it end to end

[Full feature delivery](examples/flows/full-feature-delivery.md) follows one feature, Scheduled Exports, through all fourteen steps, showing what each skill asked and wrote.
