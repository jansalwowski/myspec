---
name: feature-implement
tags: [feature, implementation, execution, parallel, worktree]
description: "Use when an approved implementation-plan.md is ready to execute. Keywords: execute plan, run plan, start implementation. Do NOT use to create plans (feature-plan) or for a plan with no Execution Order table."
---

# Feature Implement

**Announce at start:** "Executing feature-implement on `${aiDir}/features/{feature}/implementation-plan.md`."

**Autopilot:** when the user opted in, answer this skill's gates per [`_shared/autopilot.md`](../_shared/autopilot.md).

**Plugin lib:** `${CLAUDE_PLUGIN_ROOT}/lib` (helper scripts), written `<plugin lib>` in this skill's files. Type its resolved path in each command, never via a variable (`"$L/…"`): Bash does not export it, and permission rules match the command as typed.

**You never write task code.** Every file a plan task creates or modifies is written by that task's implementer subagent, whatever goes wrong — and every review finding is fixed by an implementer. When the environment gets in the way — a denied command, a missing dependency, a tool that will not run — record the task as BLOCKED or NEEDS_CONTEXT, leave it `[~]`, and ask the user what would unblock it. Code you write yourself skips the phase review, and nothing reports that it did.

**Read on demand.** This file holds the serial path. Read a branch's file when its condition holds, before acting:

| When | Read |
|------|------|
| A phase holds a `parallel:groupName` group | [parallel-tasks.md](parallel-tasks.md) |
| Front-matter sets `auto_parallel_phases: true` | [parallel-phases.md](parallel-phases.md) |
| Step 1 chose workflow mode | [workflow-args.md](workflow-args.md) |
| One-phase plan (4b) | [one-phase.md](one-phase.md) |
| Triage leaves a Critical or Important finding (4d) | [fix-loop.md](fix-loop.md) |
| At startup, the plan already holds a `[x]` or `[~]` task or an Execution Log | [resume.md](resume.md) |
| A milestone carries `**Checkpoint probes:**` | [probe-gate.md](probe-gate.md) |
| Every milestone is complete (Step 6) | [completion.md](completion.md) |

## Execution Model

A **milestone** is a vertical slice of the feature and ends at a checkpoint with the user. A **phase** is a group of tasks within a milestone, ending at a barrier and one review; nothing should break when it completes. A **task** is one implementer dispatch.

## Task Status Tracking

| Status | Set when |
|--------|----------|
| `[ ]` todo | Default in generated plans |
| `[~]` in progress | Before dispatching the task's subagent. It stays through retries and through a stopped session, which is how resume finds it |
| `[x]` done | Only after the phase review passes for that task — never before |

Flip tasks with `"${CLAUDE_PLUGIN_ROOT}/lib/plan-checkbox.sh" <plan> <N>... doing|done` (one call for several tasks), never an ad-hoc edit script. Barrier sub-steps use `[ ]`/`[x]` only.

## Execution Log (plan section)

The plan is the state that survives a crashed session. Maintain a `## Execution Log` section at the end of implementation-plan.md. Entry shapes:

- `Ruling: <what you decided> — <why> — <what it costs if wrong>`
- `Deferred minor (Phase N): <one-line finding> (file:line)`
- `Parked (Phase N): <finding> — Ruling: <why the code stands>`
- `Decision (Task N): <what> — <why>` (`Phase N, round R` for a cross-task fix) and `Not proven (Phase N): <ID>: <behavior>`
- `Probe (Milestone N): <P|D><n> <verdict> — observed: <value> — artifact: <path>`
- `Waiver (Milestone N): <P|D><n> — <the user's reason, in their words>`
- `Base (feature): <sha>`, `Base (Phase N): <sha>`, `Fix base (Phase N, round R): <sha>` — `BASE_SHA`, `PHASE_BASE`, `FIX_BASE`: the bases reviews diff from, logged so a restart can recover them
- `Scope change (spec vN): …`
- `Timing (Phase N): …` — the 4f progress line

Other restart state (review packages, verification logs) goes in the run's state directory, `$STATE` (Step 2), under a fixed name. Never `mktemp` and never a session scratchpad: a restart gets a new temp directory, and the old paths are gone.

An entry only in session context is a decision made in secret.

## Rulings, Not Stalls

Non-catastrophic conflicts (a plan ambiguity, two tasks that disagree on a detail, a review finding that contradicts the plan) are yours to decide: the spec is the authority, then the plan, then your judgment. Log every decision as a `Ruling:` and keep going.

**Hard stops — these go to the user, never a ruling:**

- An irreversible or destructive operation (data loss, dropped tables, force-push)
- A security-sensitive change (auth, secrets, permissions)
- A scope change (a plan ↔ spec contradiction the code cannot bridge, work no plan task covers, a change the user asks for): follow [scope-change.md](scope-change.md), never edit spec or plan. Not a saved review's finding: [fix-blockers.md](fix-blockers.md)
- Environment friction a dispatch cannot get past — the task is BLOCKED until the user unblocks it
- A checkpoint probe that came back FAIL or BLOCKED

## Workflow

### Step 0: Confirm Implementation Flow (BLOCKING)

When [Develop mode](../_shared/git-helpers.md#develop-mode) applies, do that instead of items 2 to 4.

1. **Inspect** ([`_shared/git-helpers.md`](../_shared/git-helpers.md)): run `"${CLAUDE_PLUGIN_ROOT}/lib/git-state.sh" {name}` once.
2. **A dirty tree is resolved first.** On a resume, [a stopped run's own marks](resume.md#leftover-marks) are committed without asking. Otherwise ask the user to commit or stash; never switch branch or create a worktree over unrelated changes. When only the feature's spec/plan files are dirty, offer to commit them.
3. **Skip the question when the branch is [already decided](../_shared/git-helpers.md#ask-where-once)**: work there and say so. Still ask for `parallel:*` groups with `checkout: main`. Also ask on `isolation: none`, unless the user said where to work. On `isolation: worktree`, never dispatch into the main checkout: use the feature's worktree if git-state prints one, else ask.
4. **Otherwise ask via `AskUserQuestion`** — question "How should implementation proceed?", header "Impl flow", recommended option first, marked `(Recommended — {why})`. With `checkout: main`, omit options that [switch branch](../_shared/git-helpers.md#main-checkout):

| Option | Recommended when | On choice |
|--------|------------------|-----------|
| Worktree `feat-{name}` | A feature worktree exists, or the plan has `[parallel:*]` groups | Enter the worktree git-state printed; else create it with EnterWorktree (or `git worktree add .claude/worktrees/feat-{name} -b feat/{name}`, `-b` only if absent), then provision: `"${CLAUDE_PLUGIN_ROOT}/lib/worktree-provision.sh" <path> --base origin/<default-branch>` |
| Current branch `{HEAD}` | HEAD is `feat/{name}` or equivalent | No-op |
| New branch `feat/{name}` | HEAD is the default branch | `git checkout -b feat/{name}`. If it exists, offer checkout vs. a numeric suffix |
| Main branch | Never; trivial fixes only | Require explicit confirmation; say why in the commit |

5. **On `isolation: none`, record an answer that keeps the code in the main checkout** (Current branch, Main branch, or the user's words) before any dispatch: `"${CLAUDE_PLUGIN_ROOT}/lib/set-isolation.sh" --this-session develop "feature-implement on {HEAD}" --this-branch` ([why](../_shared/git-helpers.md#isolation-answer)).

When barrier checks, checkpoints or probes build or serve the app, provision with `--no-symlink` and install (`_shared/worktree-provisioning.md`).

### Step 1: Parse Plan → Execution DAG

Read the plan, front-matter first.

- **Retired front-matter.** `orchestration: agent-chain` stops the run: "Retired `orchestration: agent-chain` front-matter — re-plan with /myspec:feature-plan."
- **Open questions.** An `ASK` row in the plan's `## Implied Failures` stops the run: the user answers it in /myspec:feature-plan Step 5.
- **Run mode.** `"${CLAUDE_PLUGIN_ROOT}/lib/myspec-config.sh" get orchestration.featureImplement` prints `"controller"` (also for an unrecognised value or a failed read) or `"workflow"`. Without the Workflow tool in this session, print "Workflow mode is unavailable in this session (no Workflow tool), so feature-implement runs in controller mode."

**Build the DAG:**

1. Each `### Milestone N:` heading scopes a milestone; a plan with no milestone heading is one milestone.
2. Per milestone, read the Execution Order table: nodes = tasks + barriers, edges = the `Depends On` column, phases = task groups separated by barriers. Note parallel groups: Mode `parallel:groupName` (older plans: `**parallel:groupName**`).
3. Only when the front-matter sets `auto_parallel_phases: true`: find concurrent phase sets (parallel-phases.md). Without the key, phases run serially.
4. A milestone whose first phase says `Depends On: Milestone N` starts only after that milestone is complete.

**Validate before starting:** every task in an Execution Order table has a `### Task N:` section; every parallel group has a `## Barrier:` section; parallel tasks share no file (else treat them as sequential); phase numbers are unique across milestones.

**Resume** — at startup only, on the Read on demand trigger ([resume.md](resume.md)). Mid-run, a `[~]` task is one you dispatched: leave it.

**Plan freshness** — only when the front-matter has `planned_against: <sha>`: follow [plan-freshness.md](plan-freshness.md).

### Step 2: Setup

1. Verify Step 0's chosen branch/worktree is active (`git rev-parse --abbrev-ref HEAD`). If not, re-run Step 0.
2. Record `BASE_SHA` (`git rev-parse HEAD`) and log `Base (feature): <sha>` — unless resume recovered it.
3. Set the run's state directory, which survives a restart and is never committed:

   ```bash
   "${CLAUDE_PLUGIN_ROOT}/lib/implement-state.sh" init {feature}
   ```

   It prints the absolute path `$STATE`. Run it alone: in a chain, the whole chain needs a permission prompt.
4. Set the feature's `status: in-progress` in `${aiDir}/features/index.yaml`, and create task tracking with all tasks.
5. Set the orchestration marker. Mid-run the tree is red by design; while the marker is set, the Stop hook warns instead of blocking every turn end.

   ```bash
   "${CLAUDE_PLUGIN_ROOT}/lib/session-event.sh" implement start
   ```

   Run it alone, as written, for the hook that records it. It expires after 8h; Step 3 refreshes it per phase. Remove it (`… implement stop`) on **stop** or **fresh** at a checkpoint and at the start of Step 6.

### Step 3: Execute Milestones

Walk milestones in order, and each milestone's DAG topologically.

**Before a phase's first dispatch:** refresh the orchestration marker, then run `"${CLAUDE_PLUGIN_ROOT}/lib/implement-state.sh" phase-start {feature} N`. It stamps `implement` and prints `PHASE_BASE`: log `Base (Phase N): <sha>`, once per phase (a resumed phase keeps its entry's base; a concurrent phase logs it at its merge, parallel-phases.md). Stamp each later stage as it starts: `… stamp {feature} N barrier` (4a), then `review` (4b), `fix-R` (each 4d round), and `done` (4e).

**Verification tiers.** An implementer runs only its task's Verify command plus file-scoped lint and typecheck. You run the full suite once per phase (4a), at each milestone checkpoint, and at completion.

**Dispatch one implementer per task** with [implementer-prompt.md](implementer-prompt.md), sequential tasks one at a time. Fill each dispatch with:

- The task file path, never pasted text: `"${CLAUDE_PLUGIN_ROOT}/lib/implement-state.sh" task {feature} <plan> N` writes its plan section to `$STATE/task-N.md` and prints that path. A subagent never reads the plan.
- Its Verify command and the file-scoped lint/typecheck commands ("none" when a tool cannot take a file list).
- `[Commit trailers]`: the lines your own instructions say end a commit message (a harness attribution reminder, a CLAUDE.md or project commit rule), copied verbatim, never one tool's trailer from memory. A subagent never sees those instructions. Your own commits carry the same lines.
- A named model tier (Model Selection).

| Report | Action |
|--------|--------|
| DONE | Log decisions, proceed |
| DONE_WITH_CONCERNS | Read the concerns, decide before proceeding |
| NEEDS_CONTEXT | Provide the missing info, re-dispatch |
| BLOCKED | More context, a better model, or a smaller task, then re-dispatch; else ask the user |

After 3 attempts on one task, whatever it reported, escalate: "I've made N attempts. What I tried: [list]."

**Parallel groups, concurrent phases and workflow mode** replace only this step's dispatches, per their files (Read on demand); barriers and reviews stay per phase.

### Step 4: Phase Review

After all tasks in a phase complete:

**a) Barrier.** Merge parallel task worktrees first (parallel-tasks.md). Then run the full suite once: `"${CLAUDE_PLUGIN_ROOT}/lib/verify-suite.sh" --log "$VERIFY_LOG"`, with `VERIFY_LOG="$STATE/phase-N-verify.log"`; give Bash a `timeout` above its run time (max 600000 ms, default 2 min), or `run_in_background` past 9 minutes, waited for in the turn (Monitor, until-loop): a Stop beside a live suite blocks. It skips a check that passed on this tree, runs `cleanup` after a timeout or interrupt, and records passes for the Stop hook. Append the plan's barrier commands to `VERIFY_LOG`, each headed by command and exit code. A red run still goes to review, which attributes each failure.

**b) Build the review package, then dispatch the phase reviewer** ([phase-reviewer-prompt.md](phase-reviewer-prompt.md), `mid` tier; one phase: + [one-phase.md](one-phase.md)):

```bash
PKG="$STATE/phase-N-review.diff"
"${CLAUDE_PLUGIN_ROOT}/lib/review-diff.sh" "$PHASE_BASE" "$PKG"
```

Hand the reviewer the path, never a pasted diff. Every review package comes from this helper and a recorded base (`PHASE_BASE`, `FIX_BASE`, `BASE_SHA`) — never `HEAD~1`, which drops all but the last commit. Exit 2 means the base is not a commit and no package was written: recover the base from the Execution Log, or stop for the user. Never dispatch a reviewer without a diff file.

- Pass `VERIFY_LOG`, the paths of the project standards files that cover the changed code, and the spec requirement IDs the phase touches (from task spec citations and the plan's `## Spec Coverage` table) with their text, plus each one's Test cell when that table has a Test column. In workflow mode, also pass the per-task loop results.
- Never pre-judge findings. If the prompt you are writing contains "do not flag", "don't treat X as a defect", or "at most Minor" — stop: let the reviewer raise it and rule on it in triage.
- It returns `APPROVED` or `ISSUES_FOUND` with per-finding severity (Critical / Important / Minor), plus Decisions and Not proven to log.

**c) Triage findings** (before any fix dispatch):

- **Minor** findings never enter the fix loop: log each as `Deferred minor (Phase N): …`.
- A finding labeled **plan-mandated**, or one that conflicts with the plan's text, is yours to rule on with the spec as the binding authority: log the ruling, then send it into the loop or park it. Never dismiss it because the plan mandates it, nor fix against the plan without a logged ruling.
- **Critical / Important** findings enter the fix loop.

**d) Fix loop.** Read [fix-loop.md](fix-loop.md) before a fix dispatch whenever it is not in your context. Its shape: a round is one fix dispatch plus one fresh scoped re-review ([re-review-prompt.md](re-review-prompt.md)) over a logged `Fix base`, five rounds at most. Round 1 resumes the implementer that owns the finding; later rounds dispatch a fresh one, rounds 4–5 one tier up. Tell the fixer that a finding about a rule is fixed everywhere the rule is stated or applied, not only at the cited line. After round 5 you adjudicate each open finding (the breaker) — never a round 6, and never earlier.

**e) Mark the phase complete:** flip its tasks to `[x]` (parked findings do not block — their rulings are logged) and unlock downstream phases.

**f) Progress note** — no pause:

```
✓ Phase N complete: [phase name] — 41m (implement 17m · barrier 6m · review 9m · fixes 2 rounds 9m)
  Next: Phase N+1 — [phase name] ([N tasks])
```

`"${CLAUDE_PLUGIN_ROOT}/lib/implement-state.sh" timing {feature} N` prints the durations. Log the same line as `Timing (Phase N)`.

### Step 5: Milestone Checkpoint

After all phases in a milestone complete. For the final milestone run only (b), then continue at Step 6.

**a) Verify completion:** every task in the milestone is `[x]`, and the full suite — every required check in `.claude/verification.json` — passes over the milestone's tree. Run `verify-suite.sh` as in 4a: on the tree a green barrier checked, plan and log edits under `${aiDir}/` aside, it prints `reused` per check.

**b) Probe gate** — only when the milestone carries a `**Checkpoint probes:**` block. Read [probe-gate.md](probe-gate.md), then dispatch the plugin agent `myspec:probe-executor`, never general-purpose. You never run, reword, or drop a probe yourself, and tests green is not a substitute. The gate passes only on a `PROBES_PASSED` report or a logged user `Waiver` — you do not grade it; FAIL, BLOCKED or a missing report is a hard stop.

**c) Pause and ask the user.** Print `═══ Milestone N complete: [name] ═══`, the completed tasks, the probe results (`n passed, n waived`, or "none in plan") with any demo URL and screenshot paths, and the next milestone with its task count. Then ask: **continue** here, **stop**, or **fresh** (stop; new session). Then stop any demo ([teardown](probe-gate.md#demo-teardown)).

Mark `fresh` as `(Recommended)` when the plan has more than five tasks: the controller's context degrades across milestones. On **stop** or **fresh**, remove the orchestration marker, commit everything, and say how to resume: `/myspec:feature-implement` detects progress from the `[x]` checkboxes.

### Step 6: Completion

Follow [completion.md](completion.md): required checks, holistic review, report, then ask what is next; never auto-hand-off.

## Model Selection

Map each tier name to a concrete model the runtime has; never hardcode a model ID.

| Role | Tier |
|------|------|
| Implementer — pure transcription (the task text holds the complete code) or a single-file mechanical fix | `cheap` |
| Implementer — multi-file, integration, or working from prose | `mid` |
| Phase reviewer (and a one-phase plan's only one), fix-loop re-reviewer, probe executor | `mid` |
| Fix-loop rounds 4–5 | one tier above the stuck implementer |
| Workflow mode: verify agent, and the optional check | `cheap`; the check's serious findings are re-judged on `mid` |
| Holistic reviewer | `premium` |

**Name the tier on every dispatch** — an omitted one inherits the session's, often the priciest. `mid` is the floor for any verdict that stands: the cheapest models take 2-3x the turns on multi-step work.

## Constraints

**Never:**
- Write or edit a file a plan task owns, or fix a review finding yourself — not after a denied command, not to save a dispatch. Controller-written code skips every review
- Tell a reviewer what not to flag — a suppressed finding never reaches the user; adjudicate it in triage
- Skip the barrier's verification commands
- Run two verification suites at once in one worktree — concurrent runs share caches, build output, ports, and test databases. The Stop hook can run the suite when your turn ends, so before ending a turn, wait for any subagent checking this worktree to report
- `cd` into a task or phase worktree — use `git -C <path>` and absolute paths. Why: `_shared/worktree-provisioning.md` (Controller stays out)

## Verification Checklist

- [ ] No `[~]` or `[ ]` task left in implementation-plan.md
- [ ] Every required `.claude/verification.json` check passes, run after `session-event.sh implement stop`
- [ ] The holistic verdict is READY TO MERGE, or the user accepted a lesser one; `holistic-review.md` is committed and its deferred minors triaged
- [ ] Every logged `Ruling:`, `Decision` and `Waiver:` line is in the completion report
- [ ] `git status --porcelain` is empty

## Integration

**Called by** [REQUIRED — an approved plan must exist]: `/myspec:feature-plan`
**Next** [OPTIONAL reviews, then REQUIRED completion]: `/myspec:feature-implement-review` and/or `/code-review`, then `/myspec:feature-complete`
