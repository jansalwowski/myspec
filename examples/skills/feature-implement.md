# `/myspec:feature-implement` — examples

Executes an approved `implementation-plan.md` by dispatching one implementer subagent per task, reviewing at each phase barrier, and pausing at milestone checkpoints. Always starts with a blocking question about *where* implementation should happen.

**Contents**

- [Sequential execution](#sequential-execution) — one task at a time, single phase, per-phase review at the barrier
- [Parallel group with worktree dispatch](#parallel-group-with-worktree-dispatch) — concurrent implementers in controller-made `.claude/worktrees/*` checkouts, barrier merge
- [Resume mid-milestone after interruption](#resume-mid-milestone-after-interruption) — `[x]`/`[~]`/`[ ]` handling and stale-worktree cleanup

---

## Sequential execution

The simple shape: a single-phase plan with no parallel groups. The skill first asks *where* to work, then walks tasks one at a time. Each implementer writes its task's code and tests, runs only its own task's check plus lint and typecheck on the files it touched, and commits. The full suite runs once, at the phase barrier, and the phase review reads its log.

### Setup

`favorite-reports` has a 6-task, single-milestone, single-phase plan (see [feature-plan.md single-milestone](feature-plan.md#single-milestone-plan)). All tasks `[ ]`. The user is on `main`, working tree clean.

### Invocation

```
/myspec:feature-implement favorite-reports
```

### Skill flow

#### Step 0 — Confirm implementation flow (BLOCKING)

The skill announces, then inspects git state *before* parsing the plan, with one `git-state.sh favorite-reports` call:

> Executing feature-implement on `ai/features/favorite-reports/implementation-plan.md`.

- Default branch: `main`. HEAD: `main`, in the main checkout (`checkout: main`). Working tree clean.
- No existing worktree for this feature. Plan has no `[parallel:*]` groups.

HEAD is the default branch in the main checkout, where the guard blocks branch switches, so the recommendation is a worktree and no New branch option is offered. The skill asks via `AskUserQuestion` and **waits**, because no branch was chosen for this feature yet:

> **How should implementation proceed?**
>
> - **Worktree feat-favorite-reports** (Recommended — HEAD is main in the main checkout) → `.claude/worktrees/feat-favorite-reports` (isolated)
> - **Current branch main** → continue on main
> - **Main branch** → not recommended; only for trivial fixes

User picks **Worktree**. The skill creates `.claude/worktrees/feat-favorite-reports` on `feat/favorite-reports` and provisions it, then records `BASE_SHA` (`git rev-parse HEAD`) and logs it as `Base (feature): <sha>` in the plan's Execution Log. Run from a linked worktree (`checkout: linked`), the skill would offer and recommend **New branch feat/favorite-reports** (`git checkout -b`) instead. Run files go in the gitignored state directory `.claude/state/implement/favorite-reports/` of the main checkout, which outlives the session and any worktree.

**Variant: the branch is already decided.** On `feat/favorite-reports`, Step 0 asks nothing. It says "Implementing on `feat/favorite-reports`, this feature's branch" and goes on. The user already said when to start: feature-plan's approval question has "Approve and start implementing" and "Approve and stop here".

That holds in a linked worktree. In the main checkout, git-state prints `isolation: none` when the session has no isolation answer yet. Then the isolation hook would block the first implementer's edit, and that subagent cannot ask. So Step 0 asks the flow question once, before any dispatch, with **Current branch feat/favorite-reports** recommended and **Worktree** as the other option. Had the user written "work here on this branch" in the request, it would ask nothing. On "Current branch" it runs `set-isolation.sh --this-session develop "feature-implement on feat/favorite-reports" --this-branch`, which records the answer under the session's own id (`CLAUDE_CODE_SESSION_ID`) for `feat/favorite-reports` only. git-state then prints `isolation: branch`, so a later run is not taken for a develop-mode session. The hook lets the implementers edit and asks nothing more on this branch; after a switch to `main` it asks again. Tasks still commit on the branch.

**Variant: a develop-mode session.** Had the session answered `develop` at the isolation prompt, feature-plan would have left the feature's files uncommitted. Step 0 asks nothing. It runs `promote-to-worktree.sh --branch feat/favorite-reports --base main --no-pr --only .ai/features/favorite-reports/ --only .ai/features/index.yaml`. That commits the files on `feat/favorite-reports` in a new worktree, pushes the branch, and clears them from the main checkout, which stays on `main`. Implementation continues in that worktree, and feature-complete later opens the PR from it. Had init's setup files still been uncommitted (`.myspec.json` untracked), Step 0 would first promote them as `chore: set up myspec` and then add the feature with `--append`, so the branch starts with two commits.

#### Step 1 — Parse plan → DAG

Parses the Execution Order table: 6 sequential tasks, no barriers between them — they form a single phase ending at one barrier. One milestone.

**Resume detection:** all checkboxes `[ ]`. Fresh run.

**Plan freshness:** the front-matter carries `planned_against: <sha>`, so the skill runs `plan-freshness.sh check <sha> main <Modify: paths>`. The helper fetches and diffs three-dot from that SHA to `origin/main`, so the branch's own commits are not drift and a lagging local `main` never diffs empty. It exits 0 and prints `fresh`. Had a file changed, it would exit 1 with `stale` and the paths, and the skill would warn, log a `Ruling:`, and tell the affected task's implementer. Had the SHA been squashed away or the fetch failed, it would exit 2 with `unknown: <reason>`, and the skill would warn that freshness cannot be verified rather than proceed as if nothing changed.

**Setup** also sets the orchestration marker with `"${CLAUDE_PLUGIN_ROOT}/lib/session-event.sh" implement start`, which the PostToolUse hook records in the session's state file. Until Step 6 removes it (`implement stop`), the Stop hook reports failing verification checks at controller turn ends as a warning rather than a block — mid-run the tree is red by design, and the controller may not fix code itself. An implementer's own stop runs no check while the marker is set, and a controller turn end runs none in a checkout only implementers wrote in (each task worktree): the barrier runs the suite for the whole phase. A turn that ends while a background `verify-suite.sh` run holds the checkout runs nothing beside it and warns (it would block without the marker), so the controller waits for that run inside the turn.

#### Step 2–3 — Task dispatch loop

For T1 (migration):

1. Flips T1 `[ ]` → `[~]` before dispatching, with `"${CLAUDE_PLUGIN_ROOT}/lib/plan-checkbox.sh" <plan> 1 doing` — it edits only the `### Task 1:` section, never the Execution Order row or a milestone heading.
2. Dispatches one implementer subagent (`implementer-prompt.md`) with the path of its task file, which `implement-state.sh task favorite-reports <plan> 1` wrote to the state directory as `task-1.md` — it never reads the plan file, and the controller never writes the task text out again. The tier is named on the dispatch (`cheap` here: one file plus its test, fully specified in the task text). It also carries the commit trailers the controller's own instructions require (a harness attribution line, a project commit rule), verbatim, since the subagent never sees those instructions. The dispatch carries the task block's `**Verify at phase review:**` command (`pnpm test migrations/report_favorites`) and the file-scoped static checks (`pnpm eslint <touched files>`). The implementer writes the migration and its test, runs those two, commits with the task block's `**Commit:**` message and those trailers, self-reviews its own diff, and reports `DONE` with each command it ran and its result, and **Decisions I made: none**. It never runs the full suite, a build, or an install.
3. The skill leaves T1 at `[~]` — the only route to `[x]` is the phase review.

Repeats for T2–T6 in order, each leaving its checkbox at `[~]`. T3's report lists one decision the task text did not settle, and the controller logs it as `Decision (Task 3): unfavoriting a report that is not a favorite returns 204 — the spec names no error for it`. The implementer never spawns a reviewer of its own: review is the controller's job and is already scheduled. Had an implementer come back BLOCKED on its environment (a denied command, a missing dependency), the controller would have left that task `[~]`, recorded it as BLOCKED, and asked the user what would unblock it. It never writes a task's files itself, because code it writes skips the phase review.

#### Step 4 — Phase review (once, at the barrier)

After all 6 implementers report `DONE`, the phase hits its barrier. The controller runs the full suite once with `verify-suite.sh --log` (`pnpm test`, `pnpm typecheck`, `pnpm lint` from `.claude/verification.json`; the suite takes about 4 minutes, so the call runs in the foreground with `timeout: 360000`, above the Bash tool's 2-minute default; a suite past 9 minutes would run with `run_in_background`, and the controller would wait for it in the same turn, because a Stop beside a live suite blocks), which writes one log file that starts with the HEAD sha the run checked, each check headed by its command and exit code, and records the passes against the tree it checked. The review then runs **once for the whole phase**. The controller writes the package to `.claude/state/implement/favorite-reports/phase-1-review.diff` — `review-diff.sh "$PHASE_BASE" "$PKG"`: commit list, stat and `-U10` diff over the `PHASE_BASE` recorded before the first dispatch, never `HEAD~1`, then a list of uncommitted files (here only the plan's `[~]` edits) — and dispatches the phase reviewer (`phase-reviewer-prompt.md`, mid tier) with the package path, the log path, the six task file paths, and the spec requirement IDs the phase touches (AC-1, AC-2). The plan has one phase, so this review is also the feature's final review (`one-phase.md`): the package spans `BASE_SHA`, and the prompt carries one more section, which asks for every acceptance criterion, the callers and sibling paths of each changed symbol, the tech-spec's interfaces and edge cases, and the end-to-end path. The reviewer prompt also says the plan checkboxes are controller-managed, so the six uncommitted `[~]` marks read as run state rather than a defect:

- plan ↔ spec: the 6 tasks cover AC-1 ("favoriting persists across sessions"), AC-2 (pin-to-top) ✓
- impl ↔ plan: each task's declared files and interfaces are present ✓
- spec requirements: AC-1 and AC-2 each checked as behavior across the whole feature, not only in the task that cites them — AC-2's pin-to-top also holds on the empty-favorites path ✓
- test coverage: each in-scope acceptance criterion has a test in the diff, and the test its Spec Coverage row names (`ReportList.test` › favorites sort first for AC-2's pinning) exists and asserts the behavior. A plan without a Test column skips this per-requirement check. The reviewer reads the barrier log (all green) and reruns each task's `Verify at phase review:` command itself; the implementers' reported greens count as claims, not evidence. It never reruns the whole suite ✓
- decisions: Task 3's 204 checked against AC-1, consistent with it; no unlisted decision found in the diff ✓
- test-weakening audit: no deleted or loosened assertions, skips, disables, `as any`, or fixtures off their production values — "none found" ✓
- not proven: none — AC-1 and AC-2 each have a test the barrier ran ✓
- naming, pattern conformance, maintainability ✓
- final review: every requirement of spec.md and AC-1 and AC-2 ✅ met, no integration issue, no architecture deviation ✓
- Verdict: `APPROVED`, which here means ready to merge. The controller writes the report to `${aiDir}/features/favorite-reports/holistic-review.md` (frontmatter records `head_sha` and `verdict: ready-to-merge`).

Had the review returned findings instead, they would be triaged, never silently dropped: **Minor** findings park in the plan's `## Execution Log` (`Deferred minor (Phase 1): …`) for the holistic reviewer to triage — they never enter a fix loop. (In a one-phase plan the reviewer triages its own Minors: one that must be fixed before merge is reported as Important.) **Critical/Important** findings enter a capped loop: round 1 resumes the same implementer with the findings verbatim (its context is intact), rounds 2–5 dispatch a fresh implementer with the task file path, the open findings and a one-paragraph summary of earlier rounds (rounds 4–5 one tier up), and a finding about a rule (say, the overdue boundary) is fixed everywhere the phase states or applies it — code, tests, docs, and the spec text only when the finding says the spec is what is wrong — with each place listed in the fix report, and every round ends with a *scoped* re-review — itself a fresh dispatch carrying that summary, never resumed — that verdicts each finding ADDRESSED / NOT ADDRESSED against the fix diff only — never a full phase re-review — running just the checks the finding touches (lint on the touched files for a lint finding, the named test for a test finding). The next barrier or milestone checkpoint runs the full suite over the fix. If round 5 still leaves findings open, the Controller adjudicates each one — parked with a recorded `Ruling:` or carried into the next phase — never a round 6. And the Controller never pre-judges: a dispatch prompt containing "do not flag X" is the bug, not the finding.

#### Checkboxes close

Only now — after `APPROVED` — the skill flips all six checkboxes `[~]` → `[x]`, in one call: `plan-checkbox.sh <plan> 1 2 3 4 5 6 done`. The six commits already exist, one per task, each staging exactly that task's file list (`git add -- <paths>`, never `git add -A`) with the plan's message verbatim:

```
feat(favorite-reports): add report_favorites migration
feat(favorite-reports): add ReportFavoritesService
feat(favorite-reports): add favorites API handlers
feat(favorite-reports): add useReportFavorites hook
feat(favorite-reports): add StarButton component
feat(favorite-reports): pin favorited reports to top of list
```

The progress note carries the phase's wall-clock time per stage, which `implement-state.sh timing favorite-reports 1` prints from the timestamps in `.claude/state/implement/favorite-reports/phase-1.times`, and the same line goes to the Execution Log as `Timing (Phase 1)`:

```
✓ Phase 1 complete: Favorites end to end — 52m (implement 31m · barrier 5m · review 16m · fixes 0 rounds 0m)
```

This is the only milestone, so the skill goes directly to Step 6 (no Milestone Checkpoint prompt).

#### Step 6 — Completion + review choice

1. Removes the orchestration marker, so the Stop hook blocks on failures again, then runs `verify-suite.sh`. No fix followed the barrier, so the tree differs from the one the barrier checked only under `${aiDir}/` (checkbox flips, Execution Log lines): every check prints `reused` and nothing runs. When the turn later ends, the Stop hook finds that record newer than the session's last code write and approves without running the suite (`Suite reused: …`).
2. Finds `holistic-review.md` with no code change after its `head_sha` (`git diff --stat <head_sha> HEAD` outside `${aiDir}/` is empty), and the Execution Log has no `Parked` or `Waiver` line, so it dispatches no second reviewer over the same diff and uses that report: READY TO MERGE, **Not proven: none**. Had the review returned `ISSUES_FOUND`, there would be no report yet: after the fix loop the controller would write the full-feature package to `feature-review.diff` (`review-diff.sh "$BASE_SHA"`, over `BASE_SHA..HEAD`) and dispatch the holistic reviewer on the premium tier, named on the dispatch, as it always does for a plan with two or more phases. That reviewer gets the package path, the exit code of each required check, and the plan's Execution Log entries, and its report is committed as `holistic-review.md`.
3. Prints the completion report, evidence first, so the summary is read against what ran:

   ```
   Evidence
     pnpm test        exit 0
     pnpm typecheck   exit 0
     pnpm lint        exit 0
     probes: none in this plan
   Holistic verdict: READY TO MERGE — Not proven: none
   Milestone 1: Favorites end to end — 6 tasks, 1 phase
   Rulings I made: none
   Decisions implementers made:
     Decision (Task 3): unfavoriting a report that is not a favorite returns 204 — the spec names no error for it
   Waivers: none
   Deferred-minors triage: none logged
   ```

   Then it asks via `AskUserQuestion` — it does **not** auto-hand-off:

> **Implementation complete. What next?**
>
> - **feature-complete** → skip the reviews; sync docs, archive plan, merge (Recommended)
> - **feature-implement-review** → REQ/AC traceability, test trace, scope drift on top of holistic-review.md; persists conformance-report.md
> - **/code-review** → Claude Code's built-in bug review of the branch diff
> - **Stop here** → leave the branch as-is; continue later

`feature-complete` carries the recommendation because the holistic verdict is READY TO MERGE, every requirement and criterion came back ✅, Not proven is "none", no probe was waived, and the plan has fewer than 10 tasks — the conformance audit would re-walk criteria the holistic pass just checked. Any one of those failing moves the recommendation to `feature-implement-review`. The two review passes are **complementary, not exclusive** (conformance vs. bugs). After whichever the user picks finishes, the skill offers this same choice again so they can run the other or proceed to `feature-complete`.

**Variant: the final review finds blockers.** Had the holistic review returned `NEEDS FIXES`, for example "pinned reports lose their order after a rename (AC-2)", the report would show AC-1 ✅ and AC-2 ❌, and the question would be a different one:

> **The final review found 1 blocker. What next?**
>
> - **Fix the blockers** (Recommended)
> - **Accept them** → asks for the reason and logs it
> - **Stop here**

On **Fix the blockers** the controller first checks that the defect is still in the code. Then it appends Task 7 to the plan, in a new Phase 2, with `**Fixes:** AC-2 — partial: pinned reports lose their order after a rename (holistic-review.md)`, a verbatim AC-2 quote and a test that fails on the current code. Tasks 1 to 6 keep their text and checkboxes; one that the fix alters gets a `**Reworked by:** Task 7` line. It logs `Review fixes (round 1): order lost after a rename → Task 7` and commits the plan. Phase 2 then runs like any phase: implementer, barrier, phase review. The final review runs again on `feature-rereview-1.diff`, which holds only what changed since the first report: it verdicts the blocker, judges AC-2 again and copies the AC-1 line as unchanged. After two such rounds no option is recommended, and the user decides.

User picks **feature-implement-review** anyway. The skill invokes `/myspec:feature-implement-review favorite-reports`, which finds `holistic-review.md` with no code changed since its `head_sha` and spends its pass on traceability and test proof only.

### Result

- All 6 tasks `[x]`, six commits on `feat/favorite-reports`, checkboxes closed after the phase passed review.
- One phase review, not six.
- Routed to `/myspec:feature-implement-review` by the user's Step 6 choice, over the recommended `feature-complete`.

### Why this example matters

- **Step 0 is blocking and always asked.** Even on a clean `main` with an obvious recommendation, the skill confirms *where* to work. Silent assumption is the bug Step 0 exists to prevent; worktrees live at `.claude/worktrees/feat-{name}`, never `/tmp`.
- **Each check runs at its narrowest scope.** The implementer runs its own task's check and file-scoped lint/typecheck, which catches in seconds the slips that otherwise each cost a review round. The controller runs the full suite once per phase, and the reviewer reads that log instead of repeating it. Because the implementer could see its own tests, the reviewer audits the test diff for weakening. The implementer does not spawn a reviewer of its own either; that review is already scheduled.
- **Review is per-phase, at the barrier.** All six implementers finish, then one reviewer covers the whole phase's diff at once — spec conformance, quality, test coverage, docs — from a package file, never a pasted diff.
- **Findings are triaged, never suppressed.** The Controller may not tell a reviewer what not to flag. Minor findings park in the plan's `## Execution Log`, plan-conflicting findings get a recorded `Ruling: <what> — <why> — <what it costs if wrong>`, and every ruling resurfaces under "Rulings I made" in the Step 6 completion report.
- **One commit per task, staged by path.** Each implementer stages exactly its own file list and copies the plan's commit message verbatim, so the history reads cleanly and nothing outside the declared scope sneaks in.

---

## Parallel group with worktree dispatch

The interesting case: a plan with parallel groups. Concurrent implementers in isolated `.claude/worktrees/*` checkouts cut from the feature HEAD, merged back at the group's barrier before the phase review runs.

### Setup

`scheduled-reports` has the multi-milestone plan with parallel groups (see [feature-plan.md multi-milestone](feature-plan.md#multi-milestone-with-parallel-groups)). All tasks `[ ]`.

### Invocation

```
/myspec:feature-implement scheduled-reports
```

### Skill flow

#### Step 0 — Confirm implementation flow (BLOCKING)

Git state: on `main` in the main checkout (`checkout: main`), clean, no existing worktree, **plan has `[parallel:*]` groups**. That last fact drives the recommendation to a worktree:

> **How should implementation proceed?**
>
> - **Worktree feat-scheduled-reports** (Recommended — plan has parallel groups) → `.claude/worktrees/feat-scheduled-reports` (isolated)
> - **Current branch main** → continue on main
> - **Main branch** → not recommended

User picks **Worktree**. The skill creates `.claude/worktrees/feat-scheduled-reports` on branch `feat/scheduled-reports` (via the EnterWorktree tool, or `git worktree add .claude/worktrees/feat-scheduled-reports -b feat/scheduled-reports`), provisions it with `"${CLAUDE_PLUGIN_ROOT}/lib/worktree-provision.sh" <path> --base origin/main`, and records `BASE_SHA`. Had the milestone probes needed a production build in this worktree, it would have provisioned with `--no-symlink` and run the install there instead, since a build writing into a linked dependency directory writes into the main checkout.

#### Milestone 1 — parallel dispatch and barrier

The skill walks the DAG. **Phase 2 (`parallel:repos`)** is the showcase: T2 ScheduleRepository, T3 ExportRunRepository, disjoint file lists.

1. Runs `implement-state.sh phase-start scheduled-reports 2`, which stamps `implement` and prints HEAD: that is `PHASE_BASE`, logged as `Base (Phase 2): <sha>` in the Execution Log.
2. Creates one worktree per task from the feature HEAD — `"${CLAUDE_PLUGIN_ROOT}/lib/task-worktree.sh" create scheduled-reports-t2` and `create scheduled-reports-t3` — because harness `isolation: "worktree"` would fork from `main` and miss the Phase 1 migration. Each is provisioned from the controller's checkout: the `isolation.provision.symlink` entries (here `node_modules`) linked when the lockfile is unchanged, lint cache copied. Had `.myspec.json` set `isolation.provision.install` (say `composer install` in `api/` and `pnpm install --frozen-lockfile` at the root), each task worktree would run those steps instead of linking the dependency trees, one worktree after another before dispatch. A task whose code generation writes into a linked directory (say, a generator writing into `node_modules`) gets `--no-symlink`, and the controller runs the install in that worktree itself before dispatch, so generated output cannot write through the link (`_shared/worktree-provisioning.md` is the recipe). Only then does it mark T2 and T3 `[~]` — after `create`, so the uncommitted plan edit doesn't trip the dirty-tree warning. Then it dispatches **two implementers in one message**, each told to work from its worktree path with absolute paths and `cd <worktree> && …` in every command (a subagent's shell returns to the controller's checkout between calls), with only its file list and task text inline:
   - Implementer A → `src/features/schedules/repository.ts` (+ test)
   - Implementer B → `src/features/schedules/run-repository.ts` (+ test)
3. Both write code and tests, run their own task's check plus file-scoped lint and typecheck, commit, and report `DONE`. Neither runs the full suite in its own worktree.
4. **Barrier merge:** the controller runs `task-worktree.sh merge scheduled-reports-t2`, then `merge scheduled-reports-t3` — one at a time onto `feat/scheduled-reports`, each removing its worktree and branch. No conflicts — the file lists were disjoint. Then it runs the full suite once across the merged tree, logging it for the reviewer.
5. **Phase review** over `PHASE_BASE..HEAD` covers both tasks at once → `APPROVED`. Both checkboxes flip to `[x]`.

Had the review returned Critical/Important findings, the fix loop would run: round 1 resumes the implementer that owns the finding (its context is intact), rounds 2–5 dispatch fresh (rounds 4–5 one tier up) — all from the controller's checkout, since the task worktree is gone after the merge — and every round ends with a fresh *scoped* re-review over `FIX_BASE..HEAD` that verdicts each finding ADDRESSED / NOT ADDRESSED, running only the checks that finding touches — never a full phase re-review. Minor findings never enter the loop; they park in the plan's `## Execution Log` for the holistic reviewer to triage.

#### Step 5 — Milestone Checkpoint

After every phase in Milestone 1 passes, the skill checks the suite. Phase 5's review passed with no fix round, so the tree differs from the one its barrier passed on only by the plan's checkbox flips and Execution Log lines under `${aiDir}/`. `verify-suite.sh` prints `reused` for every check and does not run the suite a second time. The milestone carries a `**Checkpoint probes:**` block (the tech-spec sets `verification_mode: mixed`), so the controller creates `.myspec/probes/scheduled-reports/milestone-1/run-1/` in the main checkout and dispatches one `myspec:probe-executor` agent with that block verbatim and whole, the checkout path and base commit, that artifact directory, and nothing else — no spec, no phase verdicts, no implementer reports. The agent has no Edit, Write, NotebookEdit or Agent tool and loads no project CLAUDE.md, so everything it needs to start the target comes from the block's Target and Scratch env lines. The executor works through the scratch-isolation checklist (separate database, a second Redis on its own port, a "before" fingerprint of the real database and queue; no bucket in this feature), runs each probe, and reports:

> P1: PASS — observed: `201`, body `{"id":"sch_1","cadence":"WEEKLY_MONDAY"}` — artifact: `…/probes/scheduled-reports/milestone-1/run-1/p1.json`
> P2: BLOCKED — observed: `ECONNREFUSED` on the scratch `REDIS_URL` — artifact: `…/probes/scheduled-reports/milestone-1/run-1/p2.log`
> NEED: the scratch Redis at `$REDIS_URL` running
> Verdict: PROBES_BLOCKED

The scratch Redis was never started. The controller does not rerun P2 against the default Redis, and does not count the green integration test as a substitute — it puts the `NEED:` line to the user. The user starts the scratch Redis and picks **fix**; nothing in the code needs changing, so the executor is re-dispatched with the same probes and a fresh `run-2/` artifact directory (run 1's evidence stays where the Execution Log can still point at it), returns `PROBES_PASSED` with the post-run check showing the real database and queue untouched, and each probe line goes into the Execution Log. (A project that sets `probes.scratchEnvScript` in `.myspec.json` avoids this round trip: the controller passes the script to the executor, which runs it before the first writing probe and reports its exit status ahead of the checklist, so the scratch Redis is started the same way on every run. This project sets none, so the executor reports "no script".) Then the checkpoint pauses:

> ═══ Milestone 1 complete: Scheduled Reports core CRUD + cron infra ═══
>
>   Completed: T1 migration, T2 ScheduleRepository, T3 ExportRunRepository, T4 shared types, …
>   Probes:    2 passed, 0 waived
>   Next: Milestone 2 — UI + notifications (4 tasks)
>
>   continue / stop / fresh — Choice?

This plan has 12 tasks, so `fresh` carries the `(Recommended)` marker: one milestone per session. The user takes it, the skill commits and exits, and a new `/myspec:feature-implement` session picks up at Milestone 2 from the checkbox state. **Milestone 2's** `parallel:ui` phase then dispatches three implementers (SchedulesList, ScheduleForm, RunHistoryTable) in three worktrees, merged at the barrier the same way. Its checkpoint's D1 `[demo]` probe walks the schedules flow, and the executor captures each screen twice, `<step>-desktop.png` and `<step>-phone.png`, running the overflow assertion at phone width. The run-history screen reports `overflow: true` (the table's visually hidden sort labels escape a horizontal scroller with no positioned ancestor), so D1 comes back FAIL rather than SERVED: the gate stops, the finding goes through the fix loop, and a re-dispatch serves the demo with every phone shot inside the viewport. The executor of the failed run stops everything it started. The second executor leaves the served demo up, with the api and worker it needs, and writes their `demo.pids` lines. Milestone 2 is the last one, so there is no pause: the user clicks through the demo while the completion report is shown, and once they answer its question the controller stops the demo from those lines.

#### Step 6 — Completion

The required checks run, then the controller builds the full-feature review package (`feature-review.diff` in the state directory, written by `review-diff.sh` over `BASE_SHA..HEAD`) and dispatches the holistic reviewer on the premium tier with the package path, the exit code of each required check, and the plan's Execution Log entries, P1 and P2's probe lines among them. Per-phase reviews saw one phase's diff each; this one sees the feature — no overlap, and it is never skipped. Its Not proven list names one gap: the weekly cron's next-run calculation across a daylight-saving change is covered only by a test with a mocked clock. The completion report opens with the evidence — each required check with its exit code, then each probe line from the `run-2/` dispatch with its observed value and artifact — then the verdict with that Not proven line, the milestone summary, every `Ruling:` line under **Rulings I made**, every `Decision` line, and the triage, then offers the same 4-option choice (feature-implement-review / /code-review / feature-complete / Stop here). With 12 tasks and a Not proven gap, `feature-implement-review` carries the recommendation even on a READY TO MERGE verdict.

### Result

- All tasks `[x]`, one commit per task, parallel work merged at each barrier.
- Parallel implementers ran in `.claude/worktrees/scheduled-reports-t2`, `-t3`, … cut from `feat/scheduled-reports`, provisioned before dispatch.
- Per-phase reviews plus one holistic review at the end; user-chosen completion.

### Why this example matters

- **Parallel dispatch goes out in one message.** All of a group's tasks are dispatched together, each in a worktree the controller created from the feature HEAD; dispatching them one at a time serializes exactly the work the plan marked parallel. Parallelism is only worth it when each task outweighs its merge and review.
- **Worktrees live under `.claude/worktrees/`,** not `/tmp`, and they are bare. Provisioning them is part of the dispatch — an implementer that cannot install deps or run lint is a setup bug to fix in the dispatch, never a reason for the controller to absorb the task itself.
- **The barrier is where isolation ends.** Merge one worktree at a time, run the full suite once, and only then review the phase. Only one suite runs per worktree at a time; concurrent runs share caches and ports and cause timing flakes. A phase review over an unmerged tree reviews something nobody will ship.
- **`PHASE_BASE`, not `HEAD~1`.** A phase with two parallel commits plus a merge is several commits deep; `HEAD~1` silently reviews the last one.
- **Past five tasks, one milestone per session.** The checkpoint recommends `fresh` because a long multi-milestone run is dispatch-latency-bound and the controller's context degrades as it goes.
- **The controller does not grade its own milestone.** A blocked probe is the moment an adjacent signal ("the integration test is green") is most tempting; the probe gate only passes on the executor's evidence or a waiver the user gave by name, and the waiver reaches the completion report.

---

## Resume mid-milestone after interruption

The user's session died during Milestone 1, Phase 4. Some tasks are `[x]`, the in-flight ones are `[~]`, the rest `[ ]`. Re-running the skill detects this and cleans up the stale worktrees.

### Setup

The plan file when resumed:

```markdown
| Phase | Mode | Tasks | Depends On |
|-------|------|-------|------------|
| 1 | sequential | [x] T1: migration | — |
| 2 | parallel:repos | [x] T2: ScheduleRepository, [x] T3: ExportRunRepository | 1 |
| 3 | sequential | [x] T4: shared types | 2 |
| 4 | parallel:services | [~] T5: ScheduleRunner job, [~] T6: API handlers | 3 |
| 5 | sequential | [ ] T7: integration test | 4 |
... (Milestone 2 unstarted) ...
```

### Invocation

```
/myspec:feature-implement scheduled-reports
```

### Skill flow

#### Step 0 — Confirm implementation flow (still asked)

Git state inspection finds an **existing worktree for this feature** (`.claude/worktrees/feat-scheduled-reports`), so the recommendation is to reuse it:

> **How should implementation proceed?**
>
> - **Worktree feat-scheduled-reports** (Recommended — worktree already exists) → reuse `.claude/worktrees/feat-scheduled-reports`
> - **Current branch feat/scheduled-reports** → continue on the branch
> - **New branch feat/scheduled-reports-2** → fresh branch
> - **Main branch** → not recommended

User picks **Worktree** (reuse).

**Variant: the run stopped in this checkout.** Had the stopped run worked on `feat/scheduled-reports` here, its plan file would still be dirty: the T5 and T6 `[~]` flips and the Execution Log entries wait for the phase review. git-state lists only that file, and its diff only flips checkboxes and adds log lines. So Step 0 prints `Resuming over this run's own uncommitted plan state: .ai/features/scheduled-reports/implementation-plan.md.`, commits nothing, and asks nothing about it, under autopilot too (resume.md, "Own plan state"). A dirty `package.json` beside it would still stop Step 0 with the commit-or-stash question.

#### Step 1 — Resume detection

The skill scans every checkbox:

```
Detected resume state:
  - 4 tasks [x]  → already complete, skip entirely
  - 2 tasks [~]  → in-progress when the previous run stopped
  - 6 tasks [ ]  → todo

[~] is NOT "almost done" — it means a previous agent started the task and
we don't know how far it got. T5 and T6 will be re-executed from scratch.
The skill never silently flips [~] → [x]; the only path to [x] is
"task completes + phase review passes" in this run.
```

Before re-executing T5 and T6, the skill reads Phase 4's stage stamps, `.claude/state/implement/scheduled-reports/phase-4.times`. It holds only an `implement` stamp, so the barrier never started. T5 and T6 are parallel tasks: their commits sit in their task worktrees until the barrier merge, so `git log --first-parent --format=%H --grep='^Plan-Task: 5$' <PHASE_BASE>..HEAD` exits 0 with no output, and so does the same check for T6. A serial task commits straight onto the feature branch, so there the check would print its commit, and that task would go to the barrier with the rest instead of being re-dispatched (resume.md step 4). Had its last stamp been `barrier`, Phase 4 would resume at its barrier (4a) instead, merging the task worktrees rather than discarding them; had it been `review` or a fix round, at a fresh phase review (Step 4, item b); had it been `done`, the review had passed and only the `[x]` flip remained. In every case the committed tasks are not re-implemented.

The first milestone with a non-`[x]` task is Milestone 1, Phase 4 — resume there.

#### Step 2 — Inspect working tree, clean stale worktrees

Stale child worktrees from the dead run remain under `.claude/worktrees/`:

```
Worktrees still present (git worktree list):
  .claude/worktrees/scheduled-reports-t5        (last activity: 2 hours ago, uncommitted changes)
  .claude/worktrees/scheduled-reports-t6        (last activity: 2 hours ago, uncommitted changes)
```

> Found two stale worktrees from the interrupted run, both with uncommitted partial work. Their `[~]` markers mean they never passed review, so the partial code isn't trustworthy.
>
> Recommended: prune the stale worktrees and re-execute T5 and T6 from scratch.
>
> Alternative: pause so you can inspect and salvage manually — but re-execution is faster and more reliable.
>
> Reply `clean` to prune and re-execute, or `inspect` to pause.

User: `clean`. The skill runs `"${CLAUDE_PLUGIN_ROOT}/lib/task-worktree.sh" discard scheduled-reports-t5` and `discard scheduled-reports-t6`, which force-remove each worktree and delete its task branch, leaving T5/T6 at `[~]`. Without this, `create` would refuse both slugs as already existing.

#### Step 3 — Re-dispatch and continue

`BASE_SHA` and Phase 4's `PHASE_BASE` come back from their `Base (feature)` and `Base (Phase 4)` Execution Log entries rather than from whatever HEAD is now, so the holistic review still spans Milestone 1 from its first commit. The old session's temp directory died with it; the review packages and logs live in `.claude/state/implement/scheduled-reports/`. T5 and T6 are re-dispatched as fresh implementers in new worktrees from `task-worktree.sh create`, merged at the barrier, and reviewed as one phase. Only after the phase review returns `APPROVED` do they flip `[~]` → `[x]`. Phase 4 completes, the Phase 5 barrier (T7) runs, and the Milestone 1 checkpoint is reached normally.

### Result

- The 4 `[x]` tasks were skipped untouched; T5/T6 re-executed cleanly; the 6 `[ ]` tasks proceed in order.
- Stale `.claude/worktrees/scheduled-reports-t5`/`-t6` pruned; only the clean re-execution's commits land.
- Milestone 1 finishes, Milestone 2 begins.

### Why this example matters

- **The three checkbox states are load-bearing.** `[x]` skip, `[ ]` execute, `[~]` *re-execute from scratch*. The skill reads them on startup to find the resume point — without them a crashed run couldn't tell what was finished.
- **`[~]` never silently becomes `[x]`.** The only route to `[x]` is completing the task *and* passing review in the current run, so an interruption always re-runs the in-flight task — it never accidentally skips work.
- **Stale worktrees are a real failure mode** and the skill checks for them under `.claude/worktrees/`. Left behind, they collide with new dispatches or leak half-finished code into the merge. Pruning before re-dispatch is the safe default.
- **`stop` / `fresh` at a milestone checkpoint is the clean way to preempt this.** A user who expects to be interrupted can exit at a milestone boundary, leaving no `[~]` markers and a fully committed tree to resume from.
- **A scope change resumes the same way.** When the spec has to change in the middle of a plan, `feature-update` updates the spec, the tech-spec and the plan, and this skill starts again from the checkboxes. See [Change the scope mid-plan](feature-update.md#change-the-scope-mid-plan).

## Concurrent phases without a parallel marker

A plan for `report-exports`, written by `feature-plan` after this feature shipped, has no `[parallel:*]` group. Its author set `auto_parallel_phases: true` in the front-matter, and its Execution Order table lets Phases 2 and 3 run at once:

```yaml
---
title: "Report Exports -- Implementation Plan"
feature: report-exports
planned_against: 9b1c…
auto_parallel_phases: true
---
```

```markdown
| Phase | Tasks | Mode | Depends On |
|-------|-------|------|------------|
| 1 | Task 1: export_jobs table | sequential | — |
| 2 | Task 2: CSV writer, Task 3: CSV writer tests for unicode | sequential | Phase 1 |
| 3 | Task 4: export settings page | sequential | Phase 1 |
| 4 | Task 5: wire settings to the writer | sequential | Phase 2, Phase 3 |
```

### Skill flow

1. **Step 1** sees `auto_parallel_phases: true` and finds Phases 2 and 3 concurrent. Neither reaches the other through `Depends On`. Neither consumes what the other produces: Task 4's Consumes names only Task 1's `ExportJob`. Their Files and Touch only paths (`src/exports/csv/…` and `web/settings/exports/…`) share nothing, and no task runs a generator or adds a migration. It logs `Ruling: Phases 2 and 3 run concurrently — no Depends On path, no Consumes/Produces link, disjoint Files/Touch only — cost if wrong: a merge conflict at the second phase's barrier`.
2. **Step 3** runs Phase 1 as usual. It then creates `report-exports-p2` and `report-exports-p3` with `task-worktree.sh create`, marks Tasks 2 and 4 `[~]`, and dispatches both implementers in one message. Task 3 follows Task 2 inside the Phase 2 worktree.
3. Phase 3 finishes first. The controller records its `PHASE_BASE`, merges `report-exports-p3`, runs the full suite, and dispatches the phase reviewer on that phase's package alone. Phase 2's implementers keep working meanwhile.
4. After Phase 3 is marked complete, Phase 2 gets the same treatment: base, merge, suite, review, and a fix round that runs in the controller's checkout.
5. Phase 4 depends on both, so it waits for both and runs serially.

### Why this example matters

- **`Depends On` is the contract.** The controller never parallelizes two phases the table links, and it never guesses disjointness from code. Only the Files and Touch only lines count.
- **Review semantics do not change.** Each phase still gets its own barrier suite, review package and fix loop. Only the implementers overlap.
- **Opt-in per plan.** Only a plan with `auto_parallel_phases: true` runs phases concurrently. `feature-plan` writes `false` into every new plan (#592: concurrency saved 17% wall time on a 2-phase plan). A plan without the key also runs serially. An author who sets it to `true` first checks that `Depends On` names every real dependency.

## Workflow mode for the per-task loop

The project opted in with `.myspec.json` → `"orchestration": {"featureImplement": "workflow"}`, and the session has the Workflow tool. The plan is `invoice-due-dates`: one sequential phase, Task 1 (due-date rules, `mid`) and Task 2 (API fields, `cheap`).

### Skill flow

1. **Step 1** reads the key with `myspec-config.sh get orchestration.featureImplement`, which prints `"workflow"`, and the Workflow tool is present. Had it been missing, the skill would print "Workflow mode is unavailable in this session (no Workflow tool), so feature-implement runs in controller mode." and carry on as usual.
2. **Step 3** records `PHASE_BASE` and marks both tasks `[~]`, as in controller mode. It fills `implementer-prompt.md` for each task, but instead of dispatching them it starts one workflow:

   ```
   Workflow({ name: "myspec:implement-phase",
              args: { feature: "invoice-due-dates", phase: 1, mode: "sequential",
                      phaseBase: "<PHASE_BASE>", stateDir: "<main checkout>/.claude/state/implement/invoice-due-dates",
                      planPath: ".ai/features/invoice-due-dates/implementation-plan.md",
                      models: { cheap: "<small model>", mid: "<mid model>", premium: "<top model>" },
                      reviewDiff: "<plugin>/lib/review-diff.sh", standards: [".claude/rules/conventions.md"],
                      tasks: [ { id: 1, tier: "mid", workdir: "<checkout>", implementerPrompt: "…",
                                 files: ["src/billing/due_dates.py", "tests/test_due_dates.py"],
                                 verifyCommand: "pytest tests/test_due_dates.py", scopedChecks: ["ruff check src/billing/due_dates.py"],
                                 specContract: "- spec.md REQ-005: \"A paid invoice is never overdue, whatever its due date.\"" },
                               { id: 2, tier: "cheap", … } ] } })
   ```

3. **Inside the workflow**, Task 1's implementer reports DONE. The verify agent never saw the implementation. It runs `pytest tests/test_due_dates.py`, which exits 1: a paid invoice past its due date is reported overdue. That costs fix round 1 on the `mid` tier, and the second verify passes. The cheap check then claims a function name breaks the conventions file. The mid-tier re-judge reads the rule and rejects the claim, so it costs nothing. Task 2 diffs from the head Task 1's last verify saw and passes on its first run. Its implementer also reported running `mypy src`, which the verify agent never ran, so that claim lands in `notEvidenced`.
4. **The result** is `DONE` for both tasks, and Task 2 carries one `notEvidenced` entry. Neither implementer reported a decision, so both `decisions` lists are empty and no `Decision` line is logged. Task 1's `checkStats` is `{runs: 2, claims: 1, minor: 0, upheld: 0, rejected: 1, unjudged: 0}` (the check ran after each verify), Task 2's is `{runs: 1}` with everything else 0, and the controller logs them as `Check stage (Phase 1, Task 1): 2 runs, 1 claims, 0 minor, 0 upheld, 1 rejected, 0 unjudged` and `Check stage (Phase 1, Task 2): 1 runs, 0 claims, …`. Across runs, these lines show whether the check stage catches anything the phase review would not. The controller runs the barrier suite, builds the review package with `review-diff.sh`, and dispatches the phase reviewer. The prompt's "Per-Task Loop Results" section tells the reviewer that `mypy src` was claimed but never verified. The barrier log, not the claim, decides it.
5. Phase review, fix loop, checkbox flips, Execution Log, probes and the milestone checkpoint all run exactly as in controller mode.

### Variant: a project check lens

The same project also lists one of its own reviewer agents: `"orchestration": {"featureImplement": "workflow", "checkLenses": ["acme-review:ui-states"]}`. Step 3 passes it as `lenses: ["acme-review:ui-states"]`.

1. **Inside the workflow**, after each task's first verify, the `ui-states` agent reads the same diff as the built-in check, at the same time, on the model its own agent file names. In a fix round it reads the diff again only when one of its findings was upheld. It reports one `important` finding on Task 2: an error response leaves the form's submit button disabled. The `mid` re-judge upholds it, so it costs fix round 1 like a contract finding, and the fix prompt shows it as `[lens-ui-states]`.
2. **The result** carries `lensStats: {"lens-ui-states": {runs: 2, claims: 1, minor: 0, upheld: 1, rejected: 0, unjudged: 0}}` for Task 2, and `raised` holds `lens-ui-states:important`. The controller logs it with `implement-state.sh finding invoice-due-dates 1 lens-ui-states:important`, and `implement-state.sh stages` shows the lens on its own row, after `check`.
3. **Had the agent type not been installed**, the lens call would return nothing: Task 2's `notChecked` would name it, the workflow would log one line, and the task would carry on with the built-in check alone.

### Why this example matters

- **A better diff before the phase review.** The failing pytest was caught and fixed inside the task loop by an agent that did not write the code. The phase reviewer gets a green phase, not a fix round.
- **Every gate stays with the controller.** The workflow returns statuses. It never flips a checkbox, merges, runs the barrier, or rules on a finding.
- **Opt-in, and it falls back.** The default `"controller"`, an unknown value, or a session without the Workflow tool all run controller mode, so no plan or project needs to change.
