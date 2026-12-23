---
name: feature-plan
tags: [feature, planning, implementation, parallel]
description: "Use when a feature has an approved spec.md and a tech-spec.md (approved or draft) and needs an execution-ready plan with parallel task groups. Do NOT use without a tech-spec.md, or for a plan already in progress."
---

# Feature Plan

**Announce at start:** "I'm using the feature-plan skill to create the implementation plan for {feature}."

**Autopilot:** when the user opted in, answer this skill's gates per [`_shared/autopilot.md`](../_shared/autopilot.md).

**Plugin lib:** `${CLAUDE_PLUGIN_ROOT}/lib` (helper scripts), written `<plugin lib>` in this skill's files. Type its resolved path in each command, never via a variable (`"$L/…"`): Bash does not export it, and permission rules match the command as typed.

## When to Use

Check these gates in order. Read each document's `status:` frontmatter before writing anything; a gate that says Stop means no plan file is written and nothing is handed off. A sub-feature's documents live in `${aiDir}/features/{parent}/{subfeature}/`.

1. **Feature in `${aiDir}/features/`?** → No: create a spec first with `/myspec:feature-spec`. Stop.
2. **Have `tech-spec.md`?** → No: run `/myspec:feature-tech-spec` first. Stop.
3. **`spec.md` is `status: approved`?** → No: say the spec is not approved, route to `/myspec:feature-spec-review` (it sets the status), and stop. There is no override: the tech-spec and the plan both build on the approved requirements.
4. **`tech-spec.md` is `status: approved`?** → `draft`: ask with `AskUserQuestion` whether to plan from the draft, with two options and neither marked `(Recommended)` or suggested in prose: "Plan from the draft tech-spec" and "Stop — review it first (`/myspec:feature-tech-spec-review`)". Proceed only on an explicit "Plan from the draft" answer given in this session. The request to write a plan is not that answer. With no answer, or no way to ask (non-interactive run), say the tech-spec is not approved and stop. Autopilot does not answer this gate ([`_shared/autopilot.md`](../_shared/autopilot.md): no recommended option).
5. **Autopilot: spec.md's Open Questions is not "None."?** → ask the user per [`_shared/autopilot.md`](../_shared/autopilot.md#open-questions-before-planning).

All gates pass → proceed to Workflow Step 1.

## Workflow

### Step 1: Read Context

1. Read `${aiDir}/features/{feature}/tech-spec.md` — note implementation steps, file inventory, interfaces
2. Read `${aiDir}/features/{feature}/spec.md` — note requirement IDs, acceptance criteria, edge cases
3. **Sync the base**, so snippets match the code implementers will see. `$INTEGRATION` is the branch feature work merges into: the topology file's `branches.integration`, else the default branch ([`_shared/git-helpers.md`](../_shared/git-helpers.md)). Resolve the ref with `BASE=$("${CLAUDE_PLUGIN_ROOT}/lib/plan-freshness.sh" base "$INTEGRATION")`: it fetches and prints `origin/$INTEGRATION`, or `$INTEGRATION` when there is no remote. Exit 2 (fetch failed, or the branch does not exist): stop and report. Then `git merge-base --is-ancestor "$BASE" HEAD`:
   - exit 0 — HEAD already contains it
   - exit 1 — HEAD lags: `git merge --no-edit "$BASE"`; if the merge exits non-zero, `git merge --abort` and stop for the user
   - any other exit (bad ref) — stop and report; never plan against an unverified base

   After the sync, record `git rev-parse HEAD` (full 40-char SHA) as the plan header's `planned_against`: it is the tree Step 4 reads snippets from, so a branch's own earlier commits are not later mistaken for drift. `feature-implement` warns when a `Modify:` file changed after it. Also write `auto_parallel_phases: false` (concurrency saved too little time, #592); `Depends On` still names every real dependency.
4. Read existing code referenced in tech-spec (patterns to follow, files to modify) from the synced tree

While reading, collect every project-wide exact value (version floors, size/perf limits, naming rules, invariants) — these become the plan's Global Constraints section in Step 3.

### Step 2: Build Dependency Graph

For each implementation step in the tech-spec:
1. List files it creates or modifies
2. List which other steps it depends on (shared types, imports, config)
3. Mark steps that have no dependencies on each other as **parallelizable**

**Parallelism rules:**
- Two tasks are parallel-safe if they create/modify completely disjoint file sets
- A task that creates a shared type/config is a **barrier** — all tasks depending on it must wait
- Tasks modifying the same file are NEVER parallel
- When in doubt, make it sequential
- Group tasks in parallel only when each is large enough to amortise a worktree merge and review; small tasks run faster in sequence

**Phase grouping rule:** every phase pays a full barrier suite and a phase review, however small it is. Grouping is the default: put consecutive sequential tasks in one phase when each is small (one module) or they touch disjoint layers. Start a new phase only after a task that publishes a contract later tasks are written against — an API response shape, an interface another layer consumes — because a rejected contract means redoing every consumer. A dependency inside the phase (a service over the migration beside it, a component using the hook beside it) does not split it: one rejection redoes one small neighbor.

**Milestone rule:** group tasks into milestones, each a vertical slice that delivers one coherent piece of functionality and leaves the branch working. Never an "all backend" milestone followed by an "all frontend" one.
- Within a milestone, classify each task by project layer (backend/frontend, server/client, data/presentation — the project's own conventions) and order lower layers (data, services, APIs) before higher ones (UI, presentation). Across milestones, Milestone 2's backend may follow Milestone 1's frontend — that is the whole point.
- Size: 3-10 tasks per milestone, in as few phases as the phase grouping rule allows; past 10 tasks, split it. A feature under ~8 tasks is one milestone — never force more. Size a milestone as one session's work: `feature-implement` pauses at each checkpoint and recommends a fresh session past five tasks.

**Parallel candidates:** extractors or parsers for different data types, independent UI components that share no state, services for unrelated entities, test suites for independent modules. **Barriers:** shared config or types, database migrations, orchestrators that call other modules, integration tests over several components. Tag a group `[parallel:descriptiveName]`.

**Scope and files:** a tech-spec that covers several independent subsystems gets one plan per sub-feature (`/myspec:feature-decompose` if it is not split yet). Give each file one responsibility, keep files that change together together, and follow the codebase's existing structure — never restructure unasked.

### Step 3: Expand to Execution Tasks

**REQUIRED:** read [references/plan-templates.md](references/plan-templates.md) before writing any task — it carries the front-matter, Execution Order, task, and barrier templates. Convert each tech-spec implementation step into a full task using that format.

**Write the plan file as you go:** `${aiDir}/features/{feature}/implementation-plan.md` (sub-features: `${aiDir}/features/{parent}/{subfeature}/implementation-plan.md`). Steps 4 to 4.6 read and fix that file on disk.

**What the tech-spec provides:** High-level step description, file inventory, interfaces
**What the plan adds:** Exact TDD steps, test code, the phase-review verification command, commit messages, parallel group tags

**Task right-sizing (the step → task mapping is not 1:1):**
A task is the smallest unit that carries its own test cycle and is worth a fresh reviewer's gate. Fold setup, configuration, scaffolding, and docs steps into the task whose deliverable needs them; split only where a reviewer could meaningfully reject one task while approving its neighbor. The inverse holds too: several trivial same-shape changes (rename sweeps, config plumbing) are ONE task listing every file + change, not N micro-tasks — N reviewer gates on one mechanical sweep is overhead, not protection.

**Prototype before prescribing (REQUIRED for algorithms and relied-on library calls):**
A call the plan never ran reaches implementers as a mandate, and its defect surfaces a fix loop later. When a task's Step 2 holds an algorithm or a third-party call whose behavior it relies on, run that piece alone first, in a scratch directory outside the tree, on realistic inputs (the spec's edge cases, real data shapes), and put the command and observed result on the task's `**Prototype:**` line. Prototype nothing else, and never build the feature to write its plan: Step 4.6 runs the planned tests and code once, from the finished plan. Delete the scratch directory when the result is on the line. A result that contradicts the tech-spec is a tech-spec defect: say so and stop.

**Verification planning (REQUIRED when `tech-spec.md` sets `verification_mode` other than `none`, or its `### Test Hooks` names *Real inputs*):** read [references/verification-planning.md](references/verification-planning.md). It gives every milestone a `**Checkpoint probes:**` block, written now because a separate executor runs it, and a dry run of the derivation's core on the named real corpus, quoted on the `**Prototype:**` line. A `verification_mode` with no `### Test Hooks` section, or an input the rule cannot place, is a tech-spec defect: say so and stop.

**Global Constraints (REQUIRED, once per plan):**
Populate the plan's `## Global Constraints` section with the project-wide exacts collected in Step 1 — version floors, size/perf limits, naming rules, invariants — copied verbatim from `spec.md` / `tech-spec.md` with source refs. Every task's requirements implicitly include this section; per-task text must not re-derive or paraphrase these values — re-derivation is how they drift.

**Spec contract — verbatim quotes (REQUIRED per task):**
For every task, populate the `**Spec contract:**` block with verbatim quotes from `spec.md` and/or `tech-spec.md` covering this task's behavior. Paste the sentence; do NOT paraphrase. The implementer subagent does NOT read `spec.md` or `tech-spec.md` — it receives the task text and nothing else. Any requirement that does not make the spec → task translation is invisible to it. If you find yourself rewording spec language, the original wording IS the contract — quote it. If a task has no spec/tech-spec passage that constrains it, ask whether the task should exist. Quote sentences, not sections: a longer contract several tasks share (a schema, an API shape) is cited by path and heading — `tech-spec.md` → `### API Schema` — once per task, and `feature-implement` pastes it into each dispatch.

**Touch only (REQUIRED for tasks with `Modify:` files):**
For every task whose Files block contains a `Modify:` entry, populate the `**Touch only:**` line specifying which lines/sections the task is allowed to alter. This pairs with the phase reviewer's diff-scope rule — without it, reviewers flag adjacent pre-existing tech debt as regressions and implementers waste retries on out-of-scope fixes.

**Interfaces — Consumes/Produces (REQUIRED per task):**
Populate the `**Interfaces:**` block with exact signatures — names, parameter and return types from the tech-spec — for what this task consumes from earlier tasks and produces for later ones. A task's implementer sees only their own task text; this block is how they learn the names and types neighboring tasks use, and it is what makes parallel groups safe. A signature that differs between producer and consumer tasks is a plan bug — fix it before presenting.

**Blast radius — every barrier green (REQUIRED when a Produces item changes a signature, adds a required field or enum value, removes or renames a symbol, adds files to an existing directory, or adds an entity or value such as a country, code or record type):** read [references/blast-radius.md](references/blast-radius.md) and put every caller and consumer it finds in a task or barrier step. A barrier that is red by design is a plan bug.

### Step 4: Review Loop (large plans only)

For plans with **10+ tasks or 3+ milestones**, read [references/review-loop.md](references/review-loop.md) before Step 3 writes the first task, and self-review each milestone's chunk as soon as its tasks are written.

### Step 4.5: Spec Coverage Check (REQUIRED, all plans)

Step 3 makes every task quote a spec passage, not every spec passage reach a task. Nobody downstream sees the gap.

Walk the two source documents, not the plan, which shows only what is already there:

1. List every requirement and every acceptance criterion in `spec.md`, and
   every implementation step in `tech-spec.md`, in source order. Requirements
   get their own rows even when an AC seems to restate them. Use the
   IDs `spec.md` assigns (`REQ-001`, `NFR-2`); cite unprefixed
   numbered requirements as `R<n>`.
2. For each, name the task ID(s) that realize it. Match on the behavior, not on
   shared vocabulary: a task that touches the same file as an AC does not
   thereby cover it.
3. For each mapped row, name the test (file and case) that will prove it —
   usually the one the task's TDD step writes. A behavior no planned test
   asserts is a gap: add the test to the task.
4. Write the results to the plan's `## Spec Coverage` table (see
   [references/plan-templates.md](references/plan-templates.md)).

**A requirement with no task is a blocking gap.** Resolve each before
Step 5, by exactly one of:

- **Add or extend a task** so the requirement is realized, then re-quote it into
  that task's `**Spec contract:**` block (the default).
- **Mark it `DEFERRED` with a reason** in the Tasks column, and list it in Step 5.
  A deferral is the user's scope decision: never defer silently, or because a
  requirement is awkward to plan.

Do not close a gap by rewording the requirement or a task's text, or by
pointing at a task that only partly realizes it. If a requirement cannot become a task at all, the tech-spec
is missing a step: say so and stop.

**Implied failures:** then follow [references/implied-failures.md](references/implied-failures.md): find up to five likely failures the spec implies and no planned test covers; give each a test, a question to the user, or a reason.

**Check the IDs:** run `node "<plugin lib>/spec-coverage.mjs" ${aiDir}/features/{name}` and fix the findings until it exits 0. It compares only IDs, not whether a task covers them. What it cannot compare (exit 2, or a `note:` line), compare yourself; never edit the spec for it.

### Step 4.6: Plan Self-Check (REQUIRED, all plans)

Implementers paste the plan's snippets verbatim, so a defect in the plan passes them and costs a fix loop at phase review. Read the plan file from disk against `spec.md` and `tech-spec.md` and run the five checks in [references/plan-self-check.md](references/plan-self-check.md): snippets vs their spec contract, steps that contradict each other, reader-visible strings, tests that prove nothing, and probe lint. Fix each finding in the plan, record the result in the plan's `## Plan Self-Check` section, then walk that file's "Before presenting" checklist. A probe that depends on an earlier probe's writes is allowed if the probe line declares the dependency.

### Step 5: Present for Approval

First get the user's answer on every `ASK` row of `## Implied Failures`, then on every `DEFERRED` row, with its reason. Then ask in its own `AskUserQuestion` call: "The plan is ready. Approve it, and what next?", header "Approve plan", options "Approve and start implementing (Recommended)", "Approve and stop here", "Revise" (change the plan, then ask again). Only approval, never a rejected call, leads to Step 6.

### Step 6: Commit, then Hand Off (BLOCKING before feature-implement)

Uncommitted feature files are left behind when `/myspec:feature-implement` makes its worktree.

Run `"${CLAUDE_PLUGIN_ROOT}/lib/git-state.sh" {name}` ([`_shared/git-helpers.md`](../_shared/git-helpers.md)), then:

- **The session answered `develop` at the isolation prompt:** ask nothing and commit nothing. Follow [Develop mode](../_shared/git-helpers.md#develop-mode).
- **HEAD is detached (`head: HEAD`), the default branch or `default: unknown`, `$INTEGRATION`, or a `.myspec.json` `isolation.protectedBranches` glob, and not already decided:** call `AskUserQuestion`, question "Where should the plan be committed? (message: {draft})", header "Commit plan":

| Option | Does |
|--------|------|
| "Check out `feat/{name}`" if `branch: exists`, else "New branch `feat/{name}`" (Recommended); `checkout: main`: ["Worktree `feat/{name}`"](../_shared/git-helpers.md#main-checkout) | Switches (creating it if absent) and commits; Worktree promotes |
| Commit to `{HEAD}`; detached: "Stop — I'll switch branches" | Commits; Stop commits nothing |

- **Any other branch, or one [already decided](../_shared/git-helpers.md#ask-where-once) for this feature:** commit on `{HEAD}` without asking, and say so in one line.
- Never offer "Leave uncommitted" outside develop mode ("Other" covers it).
- Default message: `feat({name}): add implementation plan` (or `feat({name}): add spec, tech-spec, and implementation plan` when those are uncommitted too).
- Stage only the feature's files (plan, spec, tech-spec, `dependencies.md`, `CHANGELOG.md`, its `index.yaml` entry), never `git add -A`.

After the commit (in develop mode, after the line naming the uncommitted files), start `/myspec:feature-implement`, or stop, as Step 5 was answered.

## Task Expansion Rules

1. **Exact file paths** — from tech-spec file inventory
2. **Complete code where it is risky** — algorithms, library calls, validation, anything a Prototype line covers: not "add validation", but the actual validation code. Mechanical parts (wiring, config plumbing, re-exports) get exact signatures and test names instead. Implementers paste snippets verbatim, so each must pass the project's lint rules (e.g. rethrow with `{ cause }`) and carry no module-level side effects (resolve paths, read files, or touch globals inside functions, not at import time)
3. **TDD sequence** — write test → run (fail) → implement → run (pass) → commit
4. **Run commands** — exact verification commands with expected output (from `.claude/verification.json`)
5. **Commit messages** — conventional commits: `feat({feature}): description`
6. **Context for subagents** — each task must be self-contained; its Interfaces block carries the exact signatures it consumes and produces
7. **No duplication** — reference tech-spec for architecture/decisions, don't copy them (exact values and signatures are the exception: Global Constraints and Interfaces copy them verbatim precisely so tasks never re-derive them)
8. **Checkboxes start `[ ]`** — `feature-implement` owns `[~]` and `[x]`; the author never sets them

## Red Flags

**Never:**
- Create tasks for work not in the tech-spec (scope creep)
- Mark tasks as parallel when they share files, or leave a parallel group without its barrier
- Expand into more than ~20 tasks (if tech-spec has more steps, group related ones)

## Verification Checklist

The full per-rule checklist is "Before presenting" in [references/plan-self-check.md](references/plan-self-check.md) (Step 4.6). Before handing off:

- [ ] Every gate in When to Use passed; a draft tech-spec was planned from only on the user's explicit answer
- [ ] `## Spec Coverage` maps every requirement, acceptance criterion and tech-spec step to tasks and a test, or `DEFERRED` with a reason the user saw in Step 5; the ID check ran
- [ ] `## Plan Self-Check` records the five Step 4.6 checks, and the "Before presenting" checklist was walked
- [ ] Header holds `planned_against` (HEAD after the Step 1 sync) and `auto_parallel_phases: false`
- [ ] The plan is committed (Step 6), or in a develop-mode session left uncommitted with the line that says so

## Integration

**Called by:** `/myspec:feature-tech-spec` OPTIONAL (after tech-spec is approved)
**Next:** `/myspec:feature-implement` — REQUIRED: after the plan is approved and committed, started only on "Approve and start implementing"
