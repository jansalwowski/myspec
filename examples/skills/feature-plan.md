# `/myspec:feature-plan` — examples

Converts an approved `tech-spec.md` into an execution-ready `implementation-plan.md` with milestones, phases, parallel groups, and per-task TDD steps. The plan is what `/feature-implement` later dispatches to subagents.

One implementer subagent owns each task end to end; the plan's shape — milestones, phases, parallel groups — is what `/feature-implement` schedules against.

**Contents**

- [Single-milestone plan](#single-milestone-plan) — small feature, no parallelism
- [Multi-milestone with parallel groups](#multi-milestone-with-parallel-groups) — seams, barriers, milestone sizing
- [Plan refuses, recommends decompose](#plan-refuses-recommends-decompose) — tech-spec is too big

---

## Single-milestone plan

Most features land here: 4–8 tasks, one milestone, mostly sequential because each step depends on the previous. The plan is mechanically derived from the tech-spec, and the task blocks stay lean — one implementer agent owns each task end to end.

### Setup

`favorite-reports` (from earlier examples) has an approved tech-spec with 6 implementation steps. Each step depends on the previous (migration → service → API → hook → UI → sort logic).

### Invocation

```
/myspec:feature-plan favorite-reports
```

### Skill flow

The skill reads `references/plan-templates.md` before drafting.

#### 1. Read context

The skill loads `tech-spec.md` (6 steps, file inventory, interfaces) and `spec.md` (5 acceptance criteria).

Before reading any code it syncs the base. `backbone.yml` has no `branches` section, so the integration branch is the default branch, `main`. `plan-freshness.sh base main` fetches and prints `origin/main`, and `git merge-base --is-ancestor origin/main HEAD` exits 1: a teammate's merge changed `listReports()`, the query Task 6 modifies. The skill merges `origin/main`, reads `listReports()` from the merged tree, and records `git rev-parse HEAD` as `planned_against`.

#### 2. Build dependency graph

Each step depends on the previous one's output:

- Step 2 (service) imports the table type from Step 1's migration.
- Step 3 (API) imports the service from Step 2.
- Step 4 (hook) calls Step 3's API.
- Step 5 (UI) uses Step 4's hook.
- Step 6 (sort logic) needs the favorites data shape from Step 2.

Zero parallelism opportunities — every step is on the critical path. One milestone.

#### 3. Expand to execution tasks

```markdown
---
title: "Favorite Reports — Implementation Plan"
status: draft
based_on_tech_spec_version: 1
spec: ai/features/favorite-reports/spec.md
tech_spec: ai/features/favorite-reports/tech-spec.md
planned_against: 3f9c2a7e1b4d8c6f0a2e5b7d9c1f3a5e7b9d2c4f
auto_parallel_phases: false
created: 2026-04-30
---

## Global Constraints

> Every task's requirements implicitly include this section.

- `tech-spec.md` §Constraints: "No new runtime dependencies; favorites persist in Postgres, not localStorage"
- `spec.md` NFR-1: "Toggling a favorite reflects in the UI within 200 ms (optimistic update)"

## Execution Order

| Phase | Mode | Tasks | Depends On |
|-------|------|-------|------------|
| 1 | sequential | T1: migration, T2: ReportFavoritesService + tests | — |
| 2 | sequential | T3: API handlers + tests | Phase 1 |
| 3 | sequential | T4: useReportFavorites hook + tests, T5: StarButton component + tests, T6: pin-to-top sort + integration test | Phase 2 |
```

(Single-milestone, so the `### Milestone N:` heading is omitted and the Execution Order table stands alone.)

Six sequential tasks, three phases. Every phase pays a full barrier suite and a phase review, so small adjacent tasks share one: the migration is a few lines and the service beside it is one module; the hook and the component that uses it are each small, and the sort query sits on another layer. The API gets a phase of its own because it publishes a contract: the hook is written against its response shape, and a rejected shape would mean redoing its consumers. The StarButton depends on the hook too, but a rejected hook redoes one small neighbor in the same phase, which is cheaper than another barrier.

Each task carries a **Spec contract** block — verbatim quotes, not paraphrase — an **Interfaces** block (Consumes/Produces, exact signatures), plus a **Touch only** line whenever the Files block has a `Modify:` entry:

```markdown
### Task 2: ReportFavoritesService

**Spec contract (verbatim quotes — do NOT paraphrase):**
- `spec.md` AC-2: "A user can mark a report as a favorite, and the star reflects the favorited state immediately."
- `tech-spec.md` step 2: "ReportFavoritesService exposes add / remove / list / isFavorite, backed by ReportFavoriteRepository."
- `tech-spec.md` → `### Database Changes` (cited, not pasted — the `report_favorites` table definition, indexes, and constraints are shared by Tasks 1 and 2; `feature-implement` pastes the section into each dispatch)

**Files:**
- Create: `src/features/reports/favorites/service.ts`
- Test: `src/features/reports/favorites/__tests__/service.test.ts`

**Interfaces:**
- Consumes: `report_favorites (user_id, report_id, created_at)` table — from Task 1
- Produces: `ReportFavoritesService.add(userId: string, reportId: string): Promise<void>`, `.remove(...)` same shape, `.list(userId: string): Promise<ReportFavorite[]>`, `.isFavorite(userId: string, reportId: string): Promise<boolean>` — Tasks 3 and 6 rely on these

**Depends on:** Task 1

**Verify at phase review:** `pnpm test reports/favorites` — covers add, remove, list, isFavorite

- [ ] **Step 1: Write the failing test**
  `should add a favorite for a user+report pair`
  [test code]

- [ ] **Step 2: Implement**
  `ReportFavoritesService.add()` using `ReportFavoriteRepository`
  [implementation code]
  (repeat the cycle for remove, list, isFavorite)

- [ ] **Step 3: Commit**
  `git commit -m "feat(favorite-reports): add ReportFavoritesService"`
```

The task names its command but does not run it. The implementer writes the test and the code
and stops; the phase reviewer runs every task's command once the phase is complete.

Task 6 (modifies the existing list query) gets a **Touch only** line because its Files block contains a `Modify:`:

```markdown
**Touch only:** the ORDER BY clause and the favorites join in `listReports()`.
Do not refactor the surrounding query builder — pre-existing tech debt is out of scope.
```

Task 6 also adds a required `pinned: boolean` to `ReportRow`. The blast-radius grep finds `src/features/reports/__tests__/fixtures.ts`, which builds `ReportRow` literals, so Task 6 lists it too — without it the Phase 3 barrier fails typecheck in a file no task owns:

```markdown
- Modify: `src/features/reports/__tests__/fixtures.ts`

**Touch only:** add `pinned: false` to each `ReportRow` fixture.
```

Because the plan is one milestone and under 10 tasks, the Step 4 review loop is skipped.

#### 4.5 Spec coverage check

Step 4.5 runs on every plan, large or small. The skill walks `spec.md` and `tech-spec.md` — not the plan — and names the task behind each requirement ID, acceptance criterion, and tech-spec step:

```markdown
## Spec Coverage

| Source | Requirement (verbatim) | Tasks | Test |
|--------|------------------------|-------|------|
| spec.md REQ-001 | "Users can favorite and unfavorite any report they can view." | T2, T4 | `favorites.service.test` › toggles for a viewable report, refuses a hidden one |
| spec.md REQ-002 | "The star control is keyboard-operable and announces its state to screen readers." | T5 | `StarToggle.test` › Space toggles, aria-pressed follows |
| … | (REQ-003 → T1, T2; REQ-004 → T6) | | |
| spec.md AC-1 | "A star control appears on every report row." | T5 | `ReportList.test` › every row renders a star |
| spec.md AC-2 | "A user can mark a report as a favorite, and the star reflects the favorited state immediately." | T4, T5 | `StarToggle.test` › optimistic fill before the request resolves |
| spec.md AC-3 | "Favorites persist across sessions and devices." | T1, T2 | `favorites.repository.test` › favorite survives a new session |
| spec.md AC-4 | "Favorited reports pin to the top of the report list." | T6 | `ReportList.test` › favorites sort first |
| spec.md AC-5 | "Removing a favorite unpins the report without a page reload." | T4, T6 | `ReportList.test` › unfavorite reorders in place |
| tech-spec.md step 1 | "Add report_favorites (user_id, report_id, created_at) with a unique pair index." | T1 | `favorites.repository.test` › duplicate pair rejected |
| … | (steps 2–6 map 1:1 to T2–T6) | | |
```

Every row lands on a task and names the test that will prove it, so there is nothing to defer. The Test column is what the phase reviewer later checks per requirement: AC-4's row names a sort test, so a phase that ships pinning without that test gets an Important finding at its own review, not at conformance after every phase passed. REQ-002 is the row an AC-only walk would miss: no acceptance criterion mentions keyboard or screen-reader behavior, so it reaches T5's Spec contract only because requirements get rows of their own.

A script then compares the IDs. Here the first draft of the table had no row for REQ-004:

```
missing   REQ-004 (spec.md line 22) has no row. Map it to a task and a test, or mark it DEFERRED with a reason
spec-coverage: 9 ID(s) in spec.md, 14 row(s), 1 finding(s)
```

The skill adds the row and runs the script again until it reports 0 findings. The script compares IDs only. It cannot tell whether T6 really pins favorites, so the reviews still check that. It runs again after an answer below adds a criterion.

The table can only show what the documents say. So the skill then goes through the requirements once more and asks what can go wrong that neither document mentions. Two failures are left after it drops the ones that a test covers or that hardly ever happen:

```markdown
## Implied Failures

| Failure | Implied by | Result |
|---------|------------|--------|
| The request fails after the star already filled | AC-2 "the star reflects the favorited state" | T4: `useReportFavorites.test` › a failed request puts the star back |
| A user loses access to a report they favorited | REQ-001 "any report they can view" | ASK: does the favorite come back when access comes back, or is it removed for good? |
```

The first one has one right answer, because a star that stays filled breaks AC-2. T4 gets the test and the code, and quotes AC-2, and the test joins AC-2's row in the table above. For the second one, both behaviors fit the spec and a user would notice the difference, so no task picks one.

### Step 4.6: Plan self-check

The skill reads the plan file it wrote in Step 3 against both documents and runs the five checks in `references/plan-self-check.md`. For the fourth, a script puts the plan's own snippets into a scratch copy. The skill runs the planned tests there, breaks one behavior at a time, checks that a test notices, and deletes the copy. Three findings are fixed in the plan, and the result closes the plan:

```markdown
## Plan Self-Check

- Snippets vs spec contract: 1 fixed — T4's `unfavorite` snippet only cleared the star; AC-5 says the report also unpins without a reload, so it now refetches the pinned order
- Steps agree: 1 fixed — T5 Step 1 asserted `aria-pressed="false"` after a click that favorites; now `"true"`, matching Step 2
- Reader-visible strings: clean
- Tests that prove nothing: 9 broken, 1 fixed — T6's order test pinned the reports in the order they were created, so it passed without the sort; it now pins them in reverse
- Probe lint: not applicable (no checkpoint probes)
```

Each of these would have reached the implementer as a mandate and come back as a phase-review finding, or not at all.

### User answers, then confirms

The open failure comes before the approval, with no recommended option:

> **A user loses access to a report they favorited, and gets access again later. What happens to the favorite?** It comes back / It is removed for good

**User**: It comes back.

The skill adds AC-6 to `spec.md` ("A favorite on a report that the user can no longer view is hidden, and shows again when access returns."), gives T6 the test `ReportList.test` › favorite returns with access, adds the Spec Coverage row, and replaces the `ASK` cell with `T6` and the test. `spec_version` goes to 2 in the spec, and the tech-spec and the plan now say they are based on it. The self-check runs again on T6. Then the skill asks for the approval:

> **The plan is ready. Approve it, and what next?** Approve and start implementing (Recommended) / Approve and stop here / Revise

**User**: Approve and stop here.

### Step 6: Commit decision (BLOCKING)

One `git-state.sh favorite-reports` call shows that `HEAD` is the default branch (`main`) in the main checkout (`checkout: main`), only the feature's files are uncommitted, `feat/favorite-reports` is absent, and the repo has an `origin` remote. The guard blocks branch switches in the main checkout, so the skill offers a worktree in place of a new branch and asks:

```
Where should the plan be committed? (message: feat(favorite-reports): add implementation plan)
  - Worktree feat/favorite-reports, pushed to origin without a PR  (Recommended)
  - Commit to main
```

**User** picks the worktree. The skill runs `promote-to-worktree.sh --branch feat/favorite-reports --base main --no-pr --title "feat(favorite-reports): add implementation plan" --only .ai/features/favorite-reports/ --only .ai/features/index.yaml`. That commits the feature's files on `feat/favorite-reports` in a new worktree, pushes the branch, and clears them from the main checkout, which stays on `main`. The work continues in that worktree. With no `origin` remote, the option would read "kept local" and the branch would not be pushed. Run from a linked worktree (`checkout: linked`), the skill would offer "New branch feat/favorite-reports" and switch there.

**Variant: the branch is already decided.** Had the user picked a new branch or a worktree for the spec, `HEAD` would be `feat/favorite-reports`. The skill would commit the plan there without asking and say so in one line.

**Variant: a develop-mode session.** Had the session answered `develop` at the isolation prompt, the procedure forbids commits in the main checkout. So the skill asks nothing and commits nothing. It prints one line instead:

> Develop mode: `.ai/features/favorite-reports/` and `.ai/features/index.yaml` stay uncommitted here. `/myspec:feature-implement` Step 0 moves them to `feat/favorite-reports`.

### Result

`implementation-plan.md` written, all tasks `[ ]`, status `draft`, committed on `feat/favorite-reports`. The skill ends:

> **Next**: `/myspec:feature-implement favorite-reports` to execute the plan.

### Why this example matters

- **The Spec contract block is non-negotiable.** Every task quotes the spec/tech-spec sentence that constrains it. If a task has no such passage, that's the signal the task shouldn't exist.
- **The self-check moves fix loops to plan time.** A snippet narrower than its spec quote, or a test step that contradicts the implementation step, passes the implementer, who copies it, and surfaces only at phase review.
- **Spec Coverage is the same check run backwards.** Spec contract proves every task has a requirement; Step 4.5 proves every requirement has a task. Only the second one catches a requirement that never became a task at all — which no downstream reader can see, because the implementer gets task text and the phase reviewer gets a diff.
- **Implied Failures covers what the spec never says.** Both checks above start from the spec's sentences. A failure that no sentence mentions is found only by asking what can go wrong, and a choice that users would notice stays theirs.
- **Global Constraints and Interfaces are the anti-drift rails.** Project-wide exacts live once in the header section (every task implicitly includes them); exact signatures live in each task's Interfaces block. Task 4's hook calls `list(userId)` because Task 2's Produces line says so — an implementer who sees only their task text never guesses a name.
- **Touch only lands wherever a task modifies an existing file.** Without it, a reviewer flags adjacent pre-existing code as a regression. Task 6 touches the list query, so it scopes the diff explicitly.
- **Every barrier can be green.** A new required field breaks every literal and caller of the type, including files outside the task. Grepping consumers at plan time puts them in the task that caused the break, instead of leaving a red barrier for the phase reviewer to trace.
- **Plan against the synced base.** The pre-merge `listReports()` would have given Task 6 a snippet for a query that no longer exists; `planned_against` lets `feature-implement` warn if it moves again before Task 6 runs.
- **Phases amortise their fixed cost.** Six phases would run six full suites and six reviews for a migration, a wrapper hook and a button; three phases put a boundary only after the one task that publishes a contract.
- **Single-milestone, all-sequential is fine.** Don't split into milestones to look "complex." The milestone checkpoint at the end gives the user an exit point.
- **The commit decision is part of the skill.** Leaving the plan uncommitted is the failure mode Step 6 exists to prevent — there's no "leave uncommitted" option offered. The one exception is develop mode, where feature-implement moves the files to a branch.

---

## Multi-milestone with parallel groups

The interesting case: a tech-spec with 11–14 implementation steps, natural seams for parallelism, and two clean milestones. This is where the plan's structure does real work — parallel groups let `feature-implement` dispatch several implementers at once, and barriers say where they have to rejoin.

### Setup

`scheduled-reports` has an approved tech-spec with 11 steps. The user already ran `/feature-tech-spec` (see [feature-tech-spec.md ADR-heavy example](feature-tech-spec.md#adr-heavy-design-with-architectural-alternatives)) and confirmed two milestones. One step — the bullmq `ScheduleRunner` with retry/backoff and an AST-ish cadence resolver — is meaningfully heavier than the rest.

### Invocation

```
/myspec:feature-plan scheduled-reports
```

### Skill flow

#### 1–2. Read context + dependency graph

The skill reads the tech-spec and finds three parallel-safe seams:

- **Repos seam** — `ScheduleRepository` and `ExportRunRepository` touch different files and don't import each other.
- **Services seam** — the `ScheduleRunner` job and the API handlers can be built in parallel once shared types exist (the types file becomes the barrier).
- **UI components seam** — three list/form/history components are file-disjoint.

#### 3. Expand to execution tasks

```markdown
### Milestone 1: Core CRUD + cron infrastructure

| Phase | Tasks | Mode | Depends On |
|-------|-------|------|------------|
| 1 | Task 1: migration (schedules + export_runs) | sequential | — |
| 2 | Task 2: ScheduleRepository, Task 3: ExportRunRepository | parallel:repos | Phase 1 |
| 3 | Task 4: shared types (src/schedules/types.ts) | sequential (barrier) | Phase 2 |
| 4 | Task 5: ScheduleRunner job, Task 6: API handlers | parallel:services | Phase 3 |
| 5 | Task 7: integration test (end-to-end run) | sequential (barrier) | Phase 4 |

### Milestone 2: Settings UI + notifications

| Phase | Tasks | Mode | Depends On |
|-------|-------|------|------------|
| 6 | Task 8: SchedulesList, Task 9: ScheduleForm, Task 10: RunHistoryTable | parallel:ui | Milestone 1 |
| 7 | Task 11: SchedulesPage wires components | sequential (barrier) | Phase 6 |

**Checkpoint probes:**
- Target: `bin/serve-scratch` → API at `$SCRATCH_API_URL`, settings page at `$SCRATCH_WEB_URL/settings/schedules` (an address the everyday dev server does not use, so it cannot answer the probes)
- Scratch env: `DATABASE_URL` → the `reports_scratch` database, `REDIS_URL` → a second Redis instance, `SMTP_HOST`/`SMTP_PORT` → a local mail catcher
- Scratch setup: `bin/migrate` (Milestone 1's schedules and export_runs tables), then `bin/seed fixtures/schedules-empty.json`
- P1 [visual]: `test ID schedule-form → click its Save button; data-state = "saved"`
- P2 [visual]: `test ID schedule-row count = 1`
- P3 [api]: `curl -s "$SCRATCH_API_URL/api/schedules" | jq '.items | length'` → `1`
- D1 [demo]: open `/settings/schedules`; create a weekly schedule; open its run history — screenshot each step
```

The tech-spec sets `verification_mode: mixed`, so every milestone gets a `**Checkpoint probes:**` block — Milestone 1's carries only `[api]` probes, since nothing renders yet. Each probe is a literal assertion against a `### Test Hooks` handle with its expected value, written now, before the code exists. Milestone 2 spells out its own Scratch setup rather than "as Milestone 1": the executor starts from whatever the scratch database holds, and P2's count of 1 holds only on a freshly seeded empty table. The project sets no `probes.portSource`, so there is no Ports line and the Target keeps its `$SCRATCH_API_URL` / `$SCRATCH_WEB_URL` addresses. Had it set one (say `.dev-ports`, holding this checkout's `API_PORT` and `WEB_PORT` slots), the block would add `- Ports: .dev-ports → API_PORT, WEB_PORT` and write each address with `$API_PORT` / `$WEB_PORT`, which the executor resolves in its own checkout.

A task in a parallel group carries an isolation note, because its implementer runs in its own worktree and cannot see a sibling's files:

```markdown
### Task 2: ScheduleRepository [parallel:repos]

**Spec contract (verbatim quotes — do NOT paraphrase):**
- `spec.md` AC-1: "A user can create a schedule choosing one of the three cadence presets."
- `tech-spec.md` step 2: "ScheduleRepository persists schedules with create / get / listForUser / delete."

**Files:**
- Create: `src/features/schedules/repository.ts`
- Test: `src/features/schedules/__tests__/repository.test.ts`

**Interfaces:**
- Consumes: `schedules` table — from Task 1 migration
- Produces: `ScheduleRepository.create(input: ScheduleInput): Promise<Schedule>`, `.get(id: string)`, `.listForUser(userId: string)`, `.delete(id: string)` — Tasks 5 and 6 rely on these

**Depends on:** Task 1 (barrier)
**Parallel with:** Task 3

**Verify at phase review:** `pnpm test schedules/repository`

> **Isolation:** runs in its own worktree. Do not reference files created by Task 3.

- [ ] **Step 1: Write the failing test**
  Crafted to fail on the current codebase (asserts behavior Step 2 adds).
  [test code]

- [ ] **Step 2: Implement**
  [implementation code]

- [ ] **Step 3: Commit**
  `git commit -m "feat(scheduled-reports): add ScheduleRepository"`
```

#### Task right-sizing

**Task 8 (`SchedulesList`)** initially bundled the list table *and* the inline filter/sort controls *and* an optimistic-update hook — nine files, three separable deliverables. A reviewer could reject the hook while approving the table, which is the signal to split: Task 8 becomes `useSchedulesList` (the hook) and Task 8b becomes `SchedulesList` (the table consuming it). The skill renumbers downstream tasks and updates the Execution Order table.

**Task 5 (`ScheduleRunner` job)** is also big — bullmq registration, a retry/backoff state machine, and a cadence resolver — but it stays one task: splitting the retry machine from the cadence resolver would leave two half-tasks neither of which can be tested independently. Size is a signal, not a rule; the test cycle is the boundary.

#### Prototype before prescribing

Task 5's cadence resolver calls the project's cron library for the next run time — a relied-on library call, so the skill runs that one call in a scratch directory before writing the task. The rest of the feature is not built yet: that happens once, in Step 4.6. The tech-spec's "weekly, Monday 09:00 in the owner's timezone" crosses a DST change in the spec's own example, and the first run returns 09:00 UTC because the call defaults to UTC. Passing the timezone option fixes it, and the task prescribes that call. The skill records the passing run on the task:

```markdown
**Prototype:** `node "$SCRATCH"/next-run.mjs "0 9 * * 1" Europe/Warsaw 2026-03-27` → `2026-03-30T07:00:00Z` (09:00 local, after the DST change; without `tz` it returned 09:00Z)
```

Task 5 gets full code for the resolver. Task 6's API handlers are plumbing over the repositories, so they get exact signatures and test names, not pasted bodies.

#### Step 4: Review loop (large plans only)

12 tasks across 7 phases / 2 milestones (≥10 tasks → review loop applies). The skill self-reviews each milestone:

- Every tech-spec step → corresponding task ✓
- Parallel groups → zero file overlap ✓
- Every task has a Spec contract block; every `Modify:` task has Touch only ✓
- Every task has an Interfaces block whose signatures match between producer and consumer ✓
- Walked in execution order, every Consumes item matches an earlier Produces and nothing retired it in between ✓

Passes.

#### Step 4.5: Spec coverage check

The coverage walk finds one criterion no task realizes:

```markdown
| spec.md AC-9 | "A failed schedule run notifies the owner by email." | DEFERRED — tech-spec §Non-Goals excludes the notification transport; tracked as idea `run-failure-alerts` | — |
```

The tech-spec deliberately excluded it, so this is a scope cut rather than a planning miss — but it is still the user's call, so the skill carries it into Step 5 rather than dropping it. Had the gap been an oversight, the fix would be a new task plus the AC quoted into its Spec contract block, not a `DEFERRED` row.

### User confirms

The skill presents the plan and names the deferral:

> One acceptance criterion has no task: **AC-9** ("A failed schedule run notifies the owner by email"). The tech-spec lists the notification transport under Non-Goals, so I've marked it DEFERRED and filed `run-failure-alerts` as an idea. Confirm, or say the word and I'll add a task for it.

```
yes — defer it
```

### Step 6: Commit decision (BLOCKING)

The user is already on `feat/scheduled-reports` (not the default, integration or a protected branch), so the skill asks no question. It commits and says so in one line: "Committing to `feat/scheduled-reports`, this feature's branch: `feat(scheduled-reports): add implementation plan`".

### Result

`implementation-plan.md` with 12 tasks (after the Task 8 split), 2 milestones, and 3 parallel groups. Status `draft`.

### Why this example matters

- **Parallel groups are a file-disjointness claim, not a wish.** Each group's tasks touch strictly separate files, and the barrier after the group is where the worktrees rejoin and verification runs. A group whose tasks share a file is a plan bug.
- **Interfaces are what make parallelism safe.** Task 5 and Task 6 are written simultaneously by implementers who never see each other's code; the Produces line on Task 2 is the only place they learn the signature they both call.
- **Run it before you prescribe it.** Reading the cron library's docs would have planned the UTC bug into Task 5; one scratch run moved the fix from a phase-review round to the plan.
- **Right-sizing cuts both ways.** Task 8 split because a reviewer could reject one half and approve the other; Task 5 stayed whole because neither half has its own test cycle.
- **Vertical-slice milestones still hold.** Milestone 1 is a complete vertical (migration → repos → types → services → integration test) — testable end-to-end before any UI exists.
- **Probes are written by the planner, run by someone else.** `feature-implement` hands the Checkpoint probes block to a separate executor at each milestone; the agent that built the milestone never decides whether its verification ran.
- **Two milestones means two sessions.** Past five tasks the milestone checkpoint recommends `fresh`: a long multi-milestone run in one session is dispatch-latency-bound and the controller's context degrades as it goes.

---

## Plan refuses, recommends decompose

When a tech-spec has too many steps to fit in one plan, the skill stops and routes to `feature-decompose` — even though the tech-spec was already approved. This happens at Step 0 / Step 1, before any mode-specific work.

### Setup

A feature `analytics-dashboard` somehow ended up with an approved tech-spec containing **24 implementation steps**. The reviewer didn't catch that this should have been decomposed earlier; now it's at the planning stage.

### Invocation

```
/myspec:feature-plan analytics-dashboard
```

### Skill flow

The skill reads the tech-spec in Step 1 and counts steps. 24 is well past the ~20-task ceiling in the skill's Red Flags. Before expanding any tasks, it stops:

> The tech-spec for `analytics-dashboard` has 24 implementation steps. The recommended ceiling for a single plan is ~20 tasks — beyond that, milestone checkpoints get unwieldy and parallel groups become hard to keep file-disjoint.
>
> Looking at the steps, I see four distinct subsystems:
>
> 1. **Data ingestion pipeline** — steps 1–6 (event collectors, aggregator, storage)
> 2. **Query layer** — steps 7–11 (chart queries, caching, tenant scoping)
> 3. **Visualization components** — steps 12–18 (chart library wrappers, dashboard grid, filter panel)
> 4. **Sharing + permissions** — steps 19–24 (saved dashboards, share links, role checks)
>
> Three options:
>
> - **A) Decompose first** *(recommended)* — run `/myspec:feature-decompose analytics-dashboard`. The four subsystems become sub-features, each with its own (smaller) plan. Sharing + permissions probably ships last and may even land in `ideas/` for later.
> - **B) Single oversized plan** — I can produce a 24-task plan with 4 milestones, but `feature-implement` will spend a long time in one plan and milestone checkpoints will be the only sane interrupt point. Doable, not advisable.
> - **C) Phase by time** — pick the foundational subsystem (likely data ingestion), tighten the spec to v2 covering only that, and track the other three as follow-up features in `ideas/`.
>
> Which would you like?

### User responds

```
A — decompose
```

### Skill flow (continued)

The skill does **not** create a plan, and never reaches Step 6. It hands off:

> Skipping plan creation. Run `/myspec:feature-decompose analytics-dashboard` next. After decomposition, you'll run `/myspec:feature-tech-spec` per sub-feature (the parent's tech-spec content carries over as starting drafts), then `/myspec:feature-plan` per sub-feature.

### Result

No `implementation-plan.md` written. The user pivots to decomposition. See [feature-decompose.md](feature-decompose.md) and [flows/feature-decomposition.md](../flows/feature-decomposition.md).

### Why this example matters

- **The ~20-task ceiling is a hard stop.** The refusal happens at Step 1, before any task is expanded. The fix is a smaller scope, not a longer plan.
- **Plan-stage decomposition routing is rare but valuable.** Catching it at spec or tech-spec is preferable, but the plan stage is the last useful checkpoint before subagents start dispatching.
- **The skill names the seams.** "Steps 1–6 are ingestion, 7–11 are query layer…" — that summary is what makes the decompose path tractable. Without it, the user re-reads the tech-spec to figure out where to cut.
- **Override exists** — option B is offered so users with a deadline don't get stuck. But the recommendation is unambiguous and the consequences of B are spelled out.
- **Phasing-by-time is also offered.** Sometimes decomposition is wrong — tightening the scope to a v1 subsystem is a valid escape hatch.
