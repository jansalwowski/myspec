# Workflow Mode: args Contract and Status Table

Read from SKILL.md Step 3, when Step 1 chose workflow mode. The plugin workflow `myspec:implement-phase` (`workflows/implement-phase.js`) runs one phase's per-task loop. For each task it runs an implementer, then an independent verify agent, then a standards and spec-contract check on the cheap tier, together with any check lenses the project lists. Every serious finding is re-judged on the mid tier before it costs a fix. A task gets at most two fix rounds, and the second runs one tier up. The workflow then returns a structured result for each task. It flips no checkbox, merges nothing, runs no barrier, and asks nobody anything. The controller keeps every gate.

## Running a phase

Workflow mode replaces Step 3's implementer dispatches for a phase and nothing else. For each phase:

1. Record `PHASE_BASE` (a concurrent phase records it at its merge instead, per parallel-phases.md), create the parallel task worktrees or a concurrent phase's worktree, and mark the tasks `[~]`, exactly as in controller mode.
2. Start `Workflow({name: "myspec:implement-phase", args})`. Build `args` from the contract below, with `reviewDiff` set to `<plugin lib>/review-diff.sh` (the path SKILL.md resolves).
3. Wait for the result, and dispatch nothing for that phase meanwhile.
4. Act on each task's status per the table below, then continue at SKILL.md Step 4 — for a concurrent phase, through parallel-phases.md's per-phase steps (base, merge, then 4a).

A concurrent phase set launches one workflow per phase. If the call is refused, run that phase in controller mode and log a `Ruling:`.

## args

Pass `args` as a JSON object, not as a JSON-encoded string.

| Field | Required | Value |
|-------|----------|-------|
| `feature` | yes | the feature directory name |
| `phase` | yes | the phase number |
| `mode` | yes | `sequential`, or `parallel` for a phase whose Mode column reads `parallel:groupName` |
| `phaseBase` | yes | the sha the phase's tasks start from: `PHASE_BASE`, or for a concurrent phase the HEAD its worktree was created from (`git -C <phase worktree> merge-base HEAD <feature branch>` recovers it) |
| `stateDir` | yes | `$STATE`, absolute. The verify agent writes each task's diff here as `phase-N-task-<id>-r<round>.diff` |
| `planPath` | yes | the plan's repo-relative path. Its uncommitted checkbox edits are not counted as a dirty tree |
| `models` | yes | `{cheap, mid, premium}`: the concrete model for each tier, chosen as in the Model Selection table |
| `reviewDiff` | no | the absolute path of the plugin's `lib/review-diff.sh`, which SKILL.md gives. Without it, the verify agent runs plain `git diff` |
| `checkStage` | no | `false` skips the standards and spec-contract check and its re-judge. Default `true`. Set it only as [Measuring the check stage](#measuring-the-check-stage) says |
| `standards` | no | repo-relative paths of the project standards the check reads, such as conventions files and `.claude/rules/` files. Empty means the check covers the spec contract only |
| `lenses` | no | the agent types `myspec-config.sh get orchestration.checkLenses` prints. Each one reviews every task diff beside the check (in a fix round, only a lens with an upheld finding runs again), with the same spec contract and standards, on the model its own agent file names. An agent file without a `model:` line runs on the session's model, often the most expensive one, so give each lens one. It is told not to edit; its agent file's tools decide what it can do. It is logged as the stage `lens-<agent name>`. When an earlier lens has that stage, it becomes `lens-<plugin>-<agent name>`, or `lens-<agent name>-2` for a project agent. An entry that is not an agent type, or the same agent type listed twice, is skipped with one log line and a `notChecked` entry on every task. Empty means no lens |
| `tasks` | yes | one entry per task in the phase, in plan order |

Each `tasks` entry:

| Field | Required | Value |
|-------|----------|-------|
| `id` | yes | the task number |
| `name` | no | the task name |
| `tier` | yes | `cheap`, `mid` or `premium`: the implementer tier, chosen as in controller mode |
| `workdir` | yes | absolute path: your checkout for a sequential task, the phase worktree for every task of a concurrent phase, or the task worktree you created for a parallel one |
| `implementerPrompt` | yes | `implementer-prompt.md`'s prompt, filled exactly as for a controller-mode dispatch (task file path, context, plan drift, isolation constraint, Verify command, commit trailers) |
| `files` | yes | the paths from the task's `**Files:**` lines (Create, Modify, Test). A changed file outside them is a scope finding |
| `verifyCommand` | yes | the task's `Verify at phase review:` command, or `none` when it is a paid check ([paid-checks.md](paid-checks.md)) |
| `scopedChecks` | no | the file-scoped lint and typecheck commands you would put in the dispatch. Empty or `none` means no scoped check |
| `specContract` | no | the task's `**Spec contract:**` block, verbatim |

A missing or malformed required field returns `started: false`, `reason: "bad-args"` with a `detail`, and dispatches nothing. Fix the payload, or run the phase in controller mode.

## Result

`{started: true, phase, mode, checkStage, tasks: [...], notRun: [ids]}`. `notRun` lists the sequential tasks after a BLOCKED or NEEDS_CONTEXT task, which the workflow did not start. Each task result:

| Field | Meaning |
|-------|---------|
| `status` | `DONE`, `DONE_WITH_CONCERNS`, `OPEN_FINDINGS`, `BLOCKED` or `NEEDS_CONTEXT` |
| `rounds` | fix rounds used, 0 to 2 |
| `head`, `commits`, `changedFiles` | what the last verify run saw |
| `findings` | open findings, each tagged with a `kind`. `check` is a Verify or scoped command that exited non-zero. `scope` is a file outside `files`. `commit` means no commit since the task base. `dirty` is an uncommitted file. `base` means the base is not a commit. `contract` is an upheld standards or spec-contract finding. `lens` is an upheld lens finding, with the stage in `lens` |
| `deferredMinors` | minor findings from the check and the lenses, a lens's prefixed `[lens-<name>]`. They are never re-judged or fixed |
| `notChecked` | commands the verify agent could not run, and checks or lenses that returned nothing, and skipped lens entries. A lens that returns nothing, such as an agent type that is not installed, blocks nothing; the workflow logs it once per run |
| `notEvidenced` | checks the implementer reported running that the verify agent did not run |
| `concerns`, `summary` | from the implementer and its fix rounds |
| `decisions` | the implementer's "Decisions I made", over every round, as `{what, why}`: each default chosen, requirement interpreted, edge case left out, or scope cut the task text did not dictate |
| `checkStats` | what the check stage did: `{runs, claims, minor, upheld, rejected, unjudged}`. `runs` counts the check runs that returned; 0 means the stage never ran on this task (a BLOCKED implementer, no diff, a check that returned nothing), not that it found nothing. `claims` counts distinct findings (file and rule) over every round, so one raised again each round counts once. Each one is `minor` (deferred) or carries its best re-judge verdict: `upheld`, else `rejected`, else `unjudged`. `null` when `checkStage` was `false` |
| `lensStats` | `{<lens stage>: {runs, claims, minor, upheld, rejected, unjudged}}`, one entry per lens, counted as `checkStats` is. `{}` without lenses. `checkStage: false` does not turn the lenses off |
| `raised` | each distinct finding the verify and check stages and the lenses raised over every round, fixed ones included, as `verify:important`, `check:<severity, rejected or unjudged>` or `lens-<name>:<the same>` |

## Status → controller action

| Status | Controller action |
|--------|-------------------|
| `DONE` | Proceed. The barrier and the phase review run as in controller mode |
| `DONE_WITH_CONCERNS` | Read `concerns`, decide as in controller mode, then proceed |
| `OPEN_FINDINGS` | Proceed to the barrier. Pass the task's `findings` to the phase reviewer under "Per-Task Loop Results". The reviewer confirms or rejects each one, and confirmed ones enter Step 4d's fix loop. Do not fix them yourself, and do not launch the workflow again for them |
| `BLOCKED` / `NEEDS_CONTEXT` | Handle as in controller mode: supply the context, raise the tier, split the task, or ask the user. Then launch the workflow again with only that task and the `notRun` tasks, with `phaseBase` set to the current HEAD. That field is only the workflow's diff base: the phase review keeps the recorded `PHASE_BASE`. The task stays `[~]` |
| `started: false` | Fix the payload, or run the phase in controller mode, and log a `Ruling:` |

For every task: log its `raised` pairs with one `implement-state.sh finding` call (phase-reviewer-prompt.md; none, no call). Append each `deferredMinors` entry to the Execution Log as `Deferred minor (Phase N)`, and log its `checkStats` as `Check stage (Phase N, Task <id>): <runs> runs, <claims> claims, <minor> minor, <upheld> upheld, <rejected> rejected, <unjudged> unjudged`, as `Check stage (Phase N, Task <id>): not run` when `runs` is 0, or as `Check stage (Phase N, Task <id>): skipped` when it is `null`. Log each `lensStats` entry the same way, as `Check lens <stage> (Phase N, Task <id>): …`. Log each `decisions` entry as `Decision (Task <id>): <what> — <why>` from its two fields. Pass `notChecked`, `notEvidenced` and `decisions` to the phase reviewer: they are claims nobody verified, and the barrier's full suite and the spec are what decide them.

## Measuring the check stage

The check and its re-judge cost up to two agents per task per round, on top of the verify agent and before the phase reviewer reads the same diff. Nobody has measured whether they catch what the phase review would miss, so the stage stays only while the logs show it earning its cost.

- **Read the logged lines across runs.** `upheld` findings are the stage's catches: each cost a fix round before the phase review. `rejected` findings are re-judge spend on noise from the cheap tier. Many tasks whose check ran (`runs` above 0) with `upheld` at 0, or a phase review that keeps confirming the same findings the stage upheld, say the stage duplicates the phase review.
- **Each lens is measured the same way.** A lens costs one agent on the first pass of each task, plus one re-judge per serious finding, and nothing limits how many lenses a project lists. In a fix round a lens runs again only when one of its findings was upheld in an earlier round, so it runs at most 3 times per task: the first pass and 2 fix rounds. A lens that does not run again keeps its deferred minors and its `notChecked` line. A defect that a fix brings into its area reaches the phase review, which reads the whole phase diff. `implement-state.sh stages` lists each lens stage apart, so a lens whose `upheld` stays at 0 across runs is one to drop from `orchestration.checkLenses`.
- **Compare with it off.** When the user asks to run without the check stage, set `checkStage: false` for the whole feature, so every phase runs the same way. Log `Ruling: check stage off for <feature> at the user's request — cost if wrong: findings it would have caught reach the phase review`. Then compare the phase reviewers' Critical and Important findings and the fix rounds they cost against runs with it on.
