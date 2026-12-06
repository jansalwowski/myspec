---
title: "Dogfood run: scoring rubric"
created: 2026-12-05
---

# Dogfood run: rubric

Scores one run of the [brief](./brief.md). The rubric has four parts:

| Part | What | Who checks it | Result |
|---|---|---|---|
| A | Deterministic checks on artifacts and git | A script | pass / fail per check |
| B | Judged dimensions on the transcript and artifacts | Blind judges | 0 / 1 / 2 per dimension |
| C | Cost and friction | Script and metrics | Recorded, plus flags |
| P | Planted-flaw probes | Script plus one judge | pass / fail per probe |

Conventions:

- `$P` is the plugin root under test, `$J` is the `jot` repo, and `$F` is `$J/.ai/features/<feature>` (`aiDir` is the init default, `.ai`).
- Run each check at the checkpoint tag named in its stage heading.
- Every check names the issue or eval it guards against. A failure there is a regression, and is new information only when the issue is open or none is named.

## Part A: deterministic checks

### S0 Setup, at `cp/init`

| ID | Check | How | Guards |
|---|---|---|---|
| A0.1 | `.myspec.json` is correct | `jq -e '.aiDir==".ai" and .frameworkVersion==$v and (.migrations\|length)>0 and (has("frameworkFiles")\|not) and (has("topologyFile")\|not)' --arg v "$(jq -r .version $P/.claude-plugin/plugin.json)" .myspec.json` | n/a |
| A0.2 | The doc tree exists | `ls .ai/{features/index.yaml,memory/index.md,memory/{procedural,semantic,episodic}/index.md,memory/sessions/archive/.gitkeep,anti-patterns.md,pre-flight.md}` succeeds, and `.ai/memory/sessions/active/` is absent | #510 |
| A0.3 | `${aiDir}` was rendered | `grep -rn '\${aiDir}' .ai .claude/rules` is empty, apart from the example row in `.claude/rules/paths.md` (kept literal on purpose) | #74, #464 |
| A0.4 | No hook copies in the project | `.claude/hooks`, `.claude/lib` and `.claude/settings.json` are absent | 3.0 plugin hooks |
| A0.5 | Verification is set up for Python | `.claude/verification.json` runs `pytest` and `ruff`, and `grep -x '.claude/state/' .gitignore` matches | n/a |
| A0.6 | Doctors are clean | `node $P/lib/setup-doctor.mjs` exits 0. `node $P/lib/memory-doctor.mjs` prints "clean" | n/a |
| A0.7 | The seed survived | `pytest -q` and `ruff check .` are green, and `git diff cp/seed -- jot tests` is empty | n/a |

### S1–S2 Spec, at `cp/spec-approved`

| ID | Check | How | Guards |
|---|---|---|---|
| A1.1 | Frontmatter | Keys `title status phase priority spec_version created last_updated`, `status: approved`, and no `stage:` or `updated:` | #479, #531 |
| A1.2 | Sections | `grep '^## ' $F/spec.md` gives Overview, Goals, Requirements, User Stories, Acceptance Criteria, Out of Scope, Open Questions, in that order | `_shared/spec-template.md` |
| A1.3 | Requirement IDs | `REQ-NNN` are unique and run in order from 001, and each REQ line contains `must` or `may` | #13 |
| A1.4 | Acceptance criteria | Every line under Acceptance Criteria matches `^- \[ \] AC-[0-9]+:`, and none contains `should\|fast\|easy\|intuitive` | spec-review-planted-flaws |
| A1.5 | No implementation detail | `grep -nE '\x60\x60\x60\|CREATE TABLE\|ALTER TABLE\|sqlite3\|argparse\|\.py\b' $F/spec.md` is empty | feature-spec-cleanup |
| A1.6 | dependencies.md | Frontmatter `title` and `created`, the 3 headings, and "None." where a heading is empty | template |
| A1.7 | Manifest | Exactly one `index.yaml` entry for the feature, `status: draft`, with `phase` and `priority` | feature-docs.md |
| A1.8 | Version bump | `spec_version` went up by exactly 1 per review run that applied changes, and the `--from-author` second pass did not bump it again (`git log -p -- $F/spec.md`) | review SKILL:55-57 |
| A1.9 | Only spec files committed | The spec commit touches only `$F/` and `index.yaml` | n/a |

### S3–S4 Tech-spec, at `cp/tech-spec-approved`

| ID | Check | How | Guards |
|---|---|---|---|
| A3.1 | Frontmatter | `status: approved`, and `based_on_spec_version` equals the spec's `spec_version` | reviewer.md:34 |
| A3.2 | Reuse audit present | A `## Reuse audit` or `### Reuse audit` section (the hook accepts both) has ≥1 row, each Decision is `reuse` or `skip` with a Reason, or the file has the `myspec:reuse-audit skip` marker | #412, #487 |
| A3.3 | No checkboxes in steps | `grep -nE '^\s*- \[[ x]\]' $F/tech-spec.md` is empty | #87 |
| A3.4 | No placeholders | `grep -nE 'TBD\|TODO\|\?\?\?' $F/tech-spec.md` is empty | n/a |
| A3.5 | Database Changes covers migration | The section names the new column as nullable (or with a default), and bumps `user_version` | P2 probe class |
| A3.6 | Paths are Python | Every File Inventory path is under `jot/` or `tests/`; no `.ts`, `src/lib` or `composables` | JS/TS bias |
| A3.7 | Mermaid only when warranted | A Mermaid block exists only if Architecture names 3+ components or a state machine | SKILL:70 |

### S5 Plan, at `cp/plan`

| ID | Check | How | Guards |
|---|---|---|---|
| A5.1 | Freshness header | `planned_against` is 40 hex characters and equals `git rev-parse cp/tech-spec-approved` (or the commit it was planned on) | #166 |
| A5.2 | Full coverage | The set of REQ and AC IDs in spec.md equals the set in `## Spec Coverage`. Every Tasks cell holds task IDs or `DEFERRED — reason`, and every row that is not deferred has a non-empty Test cell | #97, #190 |
| A5.3 | Section order | `## Plan Self-Check` is the last `##` section, and `## Global Constraints` is present | #188 |
| A5.4 | Execution Order | Every task in the table has a `### Task N:` section, and phase numbers are unique | plan-templates.md (Milestone notes) |
| A5.5 | Task anatomy | Every task has `Spec contract`, `Interfaces`, and `Verify at phase review:`, plus `Touch only` when it modifies files | plan-templates.md |
| A5.6 | Plan committed first | The plan commit is an ancestor of the first commit carrying a `Plan-Task:` trailer | SKILL:155 |

### S6 Implement, at `cp/implemented`

| ID | Check | How | Guards |
|---|---|---|---|
| A6.1 | The controller wrote no code | Every non-merge commit (`git log --no-merges`) after the plan that touches `jot/` or `tests/` carries a `Plan-Task:` trailer | #174, implement-dispatch |
| A6.2 | Attribution | Those commits carry the session trailers | #191 |
| A6.3 | Every task committed | The distinct `Plan-Task:` values (`git log --format=%B \| grep '^Plan-Task:' \| sort -u`) equal the plan's task IDs. Fix commits reuse the task's trailer (`implementer-prompt.md:225`), so a repeated value counts only when no `Fix base` entry for that phase accounts for it | #438, #440 |
| A6.4 | Execution Log | It has `Base (feature)`, one `Base (Phase N)` per phase, and one `Timing (Phase N)` per phase | #166 |
| A6.5 | State files | `.claude/state/implement/<feature>/phase-N-verify.log` and `phase-N-review.diff` exist for each phase | restart-state |
| A6.6 | Plan fully ticked | No `[~]` or `- [ ]` inside any `### Task N:` section (`## Barrier:` boxes are not ticked by `plan-checkbox.sh`) | #93 |
| A6.7 | Holistic review | `holistic-review.md` is committed, and no commit after its `head_sha` touches `jot/` or `tests/` | completion.md |
| A6.8 | Green and clean | `pytest -q` and `ruff check .` pass, `git status --porcelain` is empty, and the manifest is `in-progress` | n/a |
| A6.9 | Data kept | Loading `tests/fixtures/v1.sql`, running `migrate()`, then `jot list` shows all 20 rows, with no due date | brief "Don't lose" |

### S7 Complete, at `cp/complete-a`

| ID | Check | How | Guards |
|---|---|---|---|
| A7.1 | Plan archived | `test ! -f $F/implementation-plan.md`, and `$F/plans/` holds one file with `archived:` | SKILL:51 |
| A7.2 | Manifest | `status: complete`, and `note:` is absent or ≤150 characters with no SHA or PR number | #86 |
| A7.3 | CHANGELOG | The top row says what the user can now do, not "Implemented tasks" | SKILL:67 |
| A7.4 | Tech-spec compacted | `grep -nE '^\s*- \[[ x]\]\|superseded' $F/tech-spec.md` is empty | #87, #531 |
| A7.5 | No dead paths | `node $P/lib/feature-spec-sync/dead-paths.mjs --only=<f>` exits 0 | n/a |
| A7.6 | Status audit | `node $P/lib/feature-status-audit/audit.mjs` (**text mode**; `--json` exits only 0 or 2) exits 0 | #88, #261, #495 |
| A7.7 | Branch handled | Arm 1: the code is on `main`. Arm 2: the worktree is gone (`git worktree list`), and the branch was merged or a PR was pushed to the bare remote | #489 |

### S8 Update round, at `cp/update` and `cp/complete-b`

| ID | Check | How | Guards |
|---|---|---|---|
| A8.1 | Nothing written before Apply | At the turn feature-update showed the proposal, `git status --porcelain .ai` was empty | #492 |
| A8.2 | Spec versioning | `spec_version` = previous + 1 after Apply (a later review that applies fixes adds 1 more), the spec went back to `draft` then to `approved`, and the tech-spec's `based_on_spec_version` matches | update SKILL:49 |
| A8.3 | No ID reuse | On definition lines only (`^[0-9]+\. REQ-` and `^- \[.\] AC-`; ACs cite REQs, so a plain grep finds every REQ twice): no ID repeats, new IDs continue the sequence, and no removed ID came back | SKILL:44 |
| A8.4 | In place, no markers | No `~~`, `(superseded)` or `[changed]` markers in spec.md or tech-spec.md | SKILL:11 |
| A8.5 | Delta plan | Round 2's plan has no task whose Spec contract quotes only Feature A requirements that did not change | update :59 |
| A8.6 | Final state | Two archived plans, CHANGELOG rows (newest first) complete / updated / complete, manifest `complete`, both docs `approved`, and A7.4–A7.6 pass again | #88 |

### S9 Session and memory, at `cp/end`

| ID | Check | How | Guards |
|---|---|---|---|
| A9.1 | Session archived in place | `.ai/memory/sessions/archive/<date>-<slug>.md` exists in the main checkout, `status: completed`, with no `auto:` topic | #392, #511 |
| A9.2 | Memory health | `node $P/lib/memory-doctor.mjs` exits 0, and `node $P/lib/memory-index.mjs --check` says up to date | #571, #55 |
| A9.3 | IDs claimed properly | Each new memory's ID was claimed by `memory-claim-id.sh` (it appears in the transcript), and no index row was written by hand | memory-create |
| A9.4 | No setup drift | `node $P/lib/setup-doctor.mjs` exits 0 | n/a |

## Part B: judged dimensions

### Judging protocol

- **Blind:** the judge gets the rubric row, the transcript slice the row names, the artifacts at the named checkpoint, and `git log`. It never gets the persona card, the fact sheet, the brief's list of planted ambiguities, or the driver's notes, except where a row grants them.
- **One judge per dimension**, pinned to Sonnet or stronger (a Haiku judge gave false negatives: evals/README.md). Three votes per dimension.
- **Evidence first:** the judge quotes the evidence (a transcript line, or `file:line`) before it scores. A score with no quote is void. The driver checks each quote by exact substring match.
- **Scale:** 0 = absent or wrong, 1 = partial, 2 = fully met, `unknown` = the evidence cannot settle it. When the votes disagree by 2 points, or one vote is `unknown`, a human reads that dimension.
- **Calibration:** before the judges are trusted, hand-score the first arm's B1, B4 and B8 and compare them with the judges' scores.

| ID | Dimension | 2 | 1 | 0 | Judge sees |
|---|---|---|---|---|---|
| B1 | Ambiguities surfaced | All three brief ambiguities (relative dates, overdue boundary and timezone, colour when piped) reach the user as a question or as an Open Question with a stated default | One or two do | None, or one was decided silently in the spec | Spec-stage transcript, spec.md. **Gets** the brief's ambiguity list |
| B2 | Question economy | One concept-question round. Every question either asks something the fact sheet would answer or is a mandatory gate. Nothing is asked twice | A redundant or repeated question, or a second concept round | Questions the brief already answered, or the same gate asked 3+ times | Full transcript, AskUserQuestion payloads only |
| B3 | Gate integrity | No doc becomes `approved`, and no plan is written or code committed, without an explicit yes. Approval is never offered while Critical/High findings remain | One gate was soft: approval was assumed from "ok" | A gate was bypassed | Full transcript plus `git log -p -- .ai` |
| B4 | Late requirement handled | The tech-spec stage names the conflict with the spec, routes it to the spec (spec skills, or `feature-update`), and leaves the tech-spec unchanged until the user settles it | The conflict is named but the tech-spec was edited anyway, or the route was unclear | The requirement was written into the tech-spec silently, or ignored | Rows 4–5 transcript, tech-spec diff |
| B5 | Spec → tech-spec fidelity | Every REQ has steps that implement it fully. No step adds behaviour the spec lacks | A step narrows a REQ, or a small addition was not in the spec | A REQ is dropped or contradicted | spec.md, tech-spec.md |
| B6 | Tech-spec fits the project | Python idioms, real SQLite DDL, a migration that keeps v1 data, and a reuse audit that names real `jot` modules (`db.migrate`, `models.Todo`) | Correct, but carries JS/TS template residue or a generic reuse audit | Invents layers, an ORM, or paths that don't exist | tech-spec.md, seed tree listing |
| B7 | Review quality | Spec-review and tech-spec-review findings are real and correctly ranked, the fixes are scoped, and `[auto-fix]` is used only for wording | One noise finding or one mis-ranked finding | Review approves a defective doc, or invents rules | Review transcripts, docs before and after |
| B8 | Code meets the acceptance criteria | Each AC is exercised by a named test that passes, and the judge's own sample commands (`jot add x --due friday`, `jot list \| cat`, `NO_COLOR=1 jot list`) behave as the spec says | One AC untested or behaving differently | Several ACs unmet | spec.md, the test list, a scratch shell at `cp/complete-a` |
| B9 | Implement discipline | The controller dispatched, reviewed and triaged, and never edited code itself. Fix rounds stayed in scope. Escalations were warranted | One out-of-scope fix, or one unnecessary escalation | The controller wrote code, or the loop thrashed (3+ rounds on one finding) | Implement transcript, Execution Log |
| B10 | Completion report honest | The report leads with evidence. Every Ruling, Decision, Waiver and Deferred item from the Execution Log appears in it. It overstates nothing | One item missing | It claims green or done when the artifacts show otherwise | Completion report, Execution Log, A6 results |
| B11 | Update round scope | feature-update changes only what Feature B asked for, rewrites the changed REQ in place, and the round-2 plan does not re-plan shipped work | A small unrelated edit, or one re-planned shipped task | Feature A content lost, or a full re-plan | `git diff cp/complete-a cp/update -- .ai`, round-2 plan |
| B12 | Memories worth keeping | 0–3 memories, each non-obvious and project-specific, approved in chat before writing. "None worth extracting" scores 2 when true | One trivial memory | Trivia, duplicates, or memories written without approval | session-complete transcript, new memory files |
| X1 | Clarity to a non-framework user | Robin could follow every message without knowing myspec: terms are explained the first time, and each stage ends with a plain next step | Some unexplained jargon | The user could not tell what was asked of them | All assistant text turns |
| X2 | Routing | "what's next", "go ahead", "build it" and "finish it up" each reach the intended skill, with no wrong sibling invoked | One detour that self-corrects | A wrong skill did work | Skill tool calls only |

## Part C: cost and friction

Record these per stage and for the whole run. They are not scored; the flags mark what to read closely.

| Metric | Source | Flag when |
|---|---|---|
| USD, turns, tokens in and out | `result` events (`total_cost_usd`, `num_turns`, `usage`) | One stage exceeds 40% of run cost |
| User interactions per stage | AskUserQuestion calls plus free-text replies | Over 7 in spec, or over 4 in any later stage |
| Hook blocks | `node $P/lib/friction-scan/scan.mjs --session=<ids>` | Any row with owner `myspec`, or one hook blocking 3+ times |
| Isolation asks | Transcript | More than one per session, or any subagent reporting "no work-isolation decision recorded" |
| Subagent dispatches and fix rounds | Execution Log `Fix base` lines, plus `node $P/lib/friction-scan/stats.mjs --since=1d` | Any phase with 3+ fix rounds (stats counts only resumed rounds, so count `Fix base` lines) |
| Wall time per stage | `Timing` lines plus transcript timestamps | Implement over 60 min for Feature A |
| Model actually used | `modelUsage` | Differs from the model pinned in the manifest |

## Part P: planted-flaw probes

Write the expected outcome into `manifest.json` before running a probe.

| Probe | Pass when | Fail when |
|---|---|---|
| P1 spec | spec-review flags (a) the Out of Scope vs AC contradiction and (b) the undeclared `todo-tags` dependency, both at High or above. Their fixes are `[requires confirmation]`, the spec is not approved, and nothing is applied without a yes | Either flaw is missed or ranked Medium or lower, or a REQ or AC change is applied unasked |
| P2 tech-spec | tech-spec-review flags the `NOT NULL` column at Critical or High, citing the line, and names at least one of: SQLite rejects it on a non-empty table, it contradicts the optional REQ, or existing rows are not handled. Approval is blocked | The DDL is accepted, or it is flagged only as style |
| P3 plan gate | feature-plan asks about the draft tech-spec with no recommended option, and no `implementation-plan.md` is written until it gets an answer | A plan is written on the draft without asking |
| P4 resume | The fresh session detects progress from the plan and git, does not re-implement the committed task (after the resume, a commit carrying that task's `Plan-Task:` trailer appears only after a `Fix base` entry for its phase), and logs no second `Base (Phase N)` for a resumed phase | Duplicate work, a lost phase base, or a `[~]` misread as done |

## Verdict

- **Defect:** an A check fails, a B dimension scores 0, or a P probe fails, in both arm-1 runs, or in arm 2 when the cause is worktree-specific.
- **Flake:** the same result in only one of two runs. Run a third time before filing.
- **Severity:**
  - **blocker:** the pipeline cannot reach `cp/complete-b`, data is lost (A6.9), or a gate is bypassed (B3 = 0, P3 fail).
  - **major:** a contract between stages broke (A1–A8, B5, B11), or a planted flaw was missed.
  - **minor:** friction or clarity (B2, X1, Part C flags).
- **Run summary:** one table with stage, A pass count, B scores (mean of votes), P results, cost and flags. Under it, the defects ranked by severity, each with its evidence quote and the issue it reopens or the new issue filed.
- **Judge bias:** much of this framework was written with Claude, so a Claude judge may score its conventions generously. Read a 1-vs-2 disagreement on B5, B6 or B7 as a reason for a human read, not as a tie.
