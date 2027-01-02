---
title: "Conventions for changing myspec"
purpose: "The detailed repo conventions that AGENTS.md points to: commits, content rules, quality gates, contracts, issues, PRs, releases"
updated: 2027-01-02
---

# Conventions for changing myspec

AGENTS.md holds one line per section below and links here. Read the section before you change that area.

## Commit messages

Use [Conventional Commits](https://www.conventionalcommits.org/) — `<type>(<scope>): <subject>`.

**Types used in this repo:**

| Type | Use for |
|------|---------|
| `feat` | New skill, new capability, new convention |
| `fix` | Bug fix in a skill, hook, template, or framework file |
| `refactor` | Restructuring without behavior change (decoration removal, dedup, voice cleanup) |
| `refine` | Local convention for quality refinement of an existing skill (e.g., applying skill-verify guidance) |
| `docs` | README, AGENTS.md, comments — not skill bodies (those are `feat`/`fix`/`refactor`) |
| `test` | Tests and eval cases only |
| `perf` | Same behavior, fewer tokens, less time or lower cost |
| `style` | Formatting only |
| `chore` | Version bumps, dependency updates, repo maintenance |
| `ci` | Hooks, GitHub Actions, automation |

**Common scopes:** `skills`, `<skill-name>` (e.g. `skill-verify`, `feature-implement`), `plugin`, `paths`, `upstream-sync`.

**Rules:**

- Subject line under ~70 chars, imperative mood, no trailing period.
- Multi-skill changes: use `skills` scope and list skill names in the body.
- Single-skill changes: use the skill name as the scope (e.g. `fix(feature-plan): ...`).
- Body explains the *why* — the *what* should be visible from the diff.

## One plugin tree

Since 3.0 the repo is a Claude Code plugin only: the Codex `plugins/myspec/` mirror and `.codex-plugin/` are gone (#143), so every tree has one copy. The root `hooks.json` stays: `.claude-plugin/plugin.json` declares it as the plugin hook manifest.

## Workflow scripts are Claude Code only

`workflows/*.js` are plugin Workflow scripts, run by Claude Code's Workflow tool: `feature-implement` starts `myspec:implement-phase` when `orchestration.featureImplement` is `"workflow"` (#247). No other harness has the tool, and none needs a port: the skill checks for the tool and otherwise prints one line and runs controller mode, which is complete on its own. So a workflow script may only add a way to run a step, never hold a gate. The controller keeps every checkbox, barrier, review and ruling, so a session without workflows loses speed, not checks. The runtime evaluates a script as a module body with top-level `await` and `return`, its globals (`args`, `agent`, `parallel`, `phase`, `log`, …), no Node API, and no `Date.now()` or `Math.random()`. `scripts/lint-js.sh` lints each script wrapped the same way, and a stub runtime in `scripts/tests/` tests its control flow.

## Examples track skills

`examples/` is human documentation of skill behavior and drifts silently (the Reuse-audit section shipped in v1.14.0 and reached the examples only in the 2026-07 audit). When a PR changes a skill's workflow, outputs, or gates, update the matching `examples/skills/*.md` / `examples/flows/*.md` in the same PR or state in the PR body that examples were checked and unaffected.

## Stack-agnostic content

myspec runs in JS, PHP, Python, Go, Ruby and JVM repos alike. Everything in `skills/`, `blueprints/`, `framework-files/`, `templates/`, `lib/`, `hooks/` and `examples/` is read downstream as the rule, so none of it may state one ecosystem's tooling as the rule. PRs #108 and #109 both shipped one ecosystem's tooling (Prisma, pnpm, bullmq, fixed ports) until review caught it; `feature-verify`'s File Inventory regex (`(apps|packages)/…\.(ts|tsx|vue|js|…)`) silently skipped every PHP, Python and Go path, and `backbone-audit` only knew Prisma, Drizzle and `db/schema.sql` as database markers.

- **Detection patterns are multi-language or derived from project config.** A regex, fence-tag list, marker list or extension list either covers the common stacks as data (`DATABASE_MARKERS` in `lib/backbone-audit/audit.mjs`, `KNOWN_EXTS` in `lib/feature-spec-sync/dead-paths.mjs`) or reads the project's own stack (`backbone.yml`, `${aiDir}/conventions/`). A pattern tied to `apps/`/`packages/` or to JS extensions is a bug.
- **Examples name the variable, not the command or address.** A command or address copied from an example reads as the rule. Name the variable and what it must point at (`$SCRATCH_API_URL`, "`DATABASE_URL` → the scratch database"), never `localhost:<port>` — moving to a less common port is not a fix, and the common defaults are the ones a developer's own dev server holds. Where a command is needed, give a placeholder or pair it with a non-JS one (`npm run lint` / `ruff check .`). `scripts/check-no-localhost-ports.sh` enforces the address part in CI across skills, blueprints, framework files, templates, and examples. It is not a shipped hook, because downstream projects legitimately write their own localhost URLs.
- **Before a PR**, run `git grep -niE 'prisma|pnpm|bullmq|node_modules|eslint|localhost:[0-9]' -- skills blueprints framework-files templates lib hooks examples` and read every hit you added: a multi-stack list, a test fixture, a JS-only template (`templates/mockup-preview/vue/`), or a worked example narrating one project's session is fine; a single-stack rule is not. The grep is not in CI because those legitimate hits outnumber the bugs.

## Framework file headers

Every `framework-files/**/*.md` starts with frontmatter (rules and docs: `title`, `purpose`, `updated`), and a change to one sets its `updated:` to the day of the change. `update` copies the header as framework-owned, so a stale date reaches every project and the project cannot fix it (#462). `scripts/check-framework-headers.sh` enforces both through `scripts/tests/framework-headers.test.sh`. In CI it compares each changed file with the PR's base branch, not with commit dates, so a squash merge cannot fail it on main.

## Skill quality

When writing or editing skills, follow the principles enforced by the `skill-verify` skill (`skills/skill-verify/SKILL.md`). The two highest-impact rules:

- **Descriptions are triggers, not summaries.** Start with "Use when…", avoid sequential workflow verbs ("analyzes X, generates Y, validates Z") — the agent will skip loading the body.
- **Format SKILL.md for the model, not humans.** No decorative blockquotes, horizontal rules inside body, ASCII diagrams, or all-caps imperative walls without rationale. Tables and numbered procedures are good; decoration is paid for in tokens on every load.
- **Never declare plugin-internal paths in a shipped skill's `dependencies:` block.** `skill-verify` validates `dependencies: paths:` against the *consumer* repo's working tree; a path like `skills/feature-mockup-review/references` exists here but in no consumer project, so the check would false-fail as Critical everywhere the plugin is installed. (Caught during the v1.20.0 mockup-skill audits, 2026-08-03.)
- **A dispatched subagent cannot reach the user.** Never tell one to ask the user something. Have it mark the blocked work and return a structured line naming what would unblock it (the probe executor's `NEED:` lines); the controller asks and re-dispatches with the answer in a named prompt field. Otherwise the gate stays blocked with no way for the answer to arrive. (PR #109 review, 2026-09-27.)
- **Gate on a command's exit status, not only its output.** `git diff --stat <sha> HEAD` with a sha that no longer exists (after a rebase or squash) exits 128 with empty stdout, which a skill checking "output is empty" reads as "nothing changed". Write "exits 0 with empty output". (PR #109 review, 2026-09-27.)

## Quality gates

Each check sits in the cheapest layer that can catch its failure. The reasoning and the fix-commit history behind each layer are in `maintainer/research/quality-monitoring-research-2026-09-29.md`.

| Layer | What | Where it runs |
|-------|------|---------------|
| Static lint | `node scripts/lint-skills.mjs`: frontmatter, "Use when" + "Do NOT" description rules, dead links and anchors, step pointers, size budget | pre-commit (staged content), CI |
| JS lint | `scripts/lint-js.sh`: pinned `eslint:recommended` on `lib/` and `workflows/`, the JS the plugin runs in every consumer's sessions (nothing is copied into projects since 3.0, #272) | pre-commit (staged lib and workflow JS, skipped when eslint can't run), CI |
| Shell lint | `scripts/lint-sh.sh`: ShellCheck at default severity on `hooks/` and `lib/` (tests included). Suppress with an inline `# shellcheck disable=SCxxxx # reason`; the `tests/.shellcheckrc` files cover only the assertion idioms | pre-commit (staged scripts, skipped when shellcheck is absent), CI (pinned version) |
| Deterministic tests | `lib/tests`, `hooks/tests`, `scripts/tests`, run by `scripts/run-suites.sh` | CI; locally `scripts/run-suites.sh --changed` (the suites your changes reach, side by side), never a loop over suites |
| macOS suites | `scripts/macos-check.sh`: the `lib/` and `hooks/` suites (not `no-jq*`: macOS ships jq) with the tools macOS ships. No CI job does this. Passes are remembered per file tree and tool versions | After the last merge before a release, and `/release` preflight, on a Mac |
| Behavioural evals | `evals/` via `scripts/evals/run.sh` (`claude plugin eval`) | pre-push (changed skills only, 1 run, Sonnet, report-only), `/release` (release suite: `evals/README.md`, "Tiers") |
| Release check | `scripts/evals/release-check.sh`: 2 `regression` cases that fail every run, or 6 that fail their first run; the last release's scores in `quality/baselines/` stand next to them | `/release`; a failed verdict on a model `quality/release-check.json` lists in `"gateModels"` (Sonnet) blocks the release when `"gate": true`; other models are report-only |

This repo has no `.claude/verification.json` on purpose: pre-commit and CI run these checks, so the Stop hook has no command to repeat. `/myspec:doctor` must not report it as missing.

Evals run only on the maintainer's Claude Code login. There is no API budget, so there is no CI eval job. Enable the git hooks once per clone with `scripts/install-git-hooks.sh`. Agents pushing from inside Claude Code skip the pre-push evals by default: run `scripts/evals/run.sh --mode changed` yourself with a long enough Bash timeout.

- **A new skill or a changed trigger gets an eval case.** Add a `skill:<name>` tag so pre-push selects it. Include at least one deterministic grader, and show that each grader can fail before trusting it (`evals/README.md`).
- **A fixed regression gets a test in the cheapest layer.** Use a lint rule for a structural mistake, a bash test for hook or lib logic, and an eval only when the fix lives in skill prose. A new test must fail with the fix reverted.
- **A flaky case moves to the `capability` tier; don't loosen its threshold.** A score that moves by one case between runs is noise at 15 cases. Read the transcript before editing a skill to chase it.
- **No apostrophes inside `$(cat <<EOF …)` heredocs in hook scripts.** Bash's command-substitution scanner treats the unmatched quote as an open string and the script fails to parse with a misleading error. Run `bash -n` on every hook after any message-text edit.

## Paths in skills, blueprints, and templates

Everything in `skills/`, `blueprints/`, `framework-files/`, and `templates/` is read by downstream models inside other people's repos. Hardcoded absolute paths (`/Users/<you>/...`) and resolved aiDir values (`ai/features/...`) leak local layout.

- Use `${aiDir}/...` for any framework-managed doc — `init` substitutes per-project.
- Use repo-relative paths (`src/foo.ts`) for codebase file references in examples and tables.
- Use `<repo_root>` / `<encoded_cwd>` placeholders when an example genuinely needs to show an absolute path.
- The `no-absolute-paths.sh` PreToolUse hook denies a Write or Edit whose proposed content violates this, reading only what the call adds (never the file on disk), and the Stop gate checks the lines a Bash write added (`lib/stop-gate/content.sh`). It checks doc files anywhere and every file under `.claude/`, `docs/` and the aiDir, so a `.sh` or `.mjs` in `lib/` or `hooks/` is not covered; check those by hand. The rule it enforces is also shipped to downstream projects as `framework-files/rules/paths.md`.

## Config contracts between blueprints and skills

Some blueprints and skills share a config file whose **section headings are the API**. The mockup surface is the concrete case (v1.20.0): `blueprints/mockup.md` generates `${aiDir}/conventions/mockup-design.md`, and both `feature-mockup` and `feature-mockup-review` read its sections *by name* at silent recon (*Always*, *Style baseline*, *Imports*, *Data model source*, *Component library*, *Detection patterns*, *Repeated user feedback*). Renaming a heading in any one of the three files silently breaks the other two — there is no runtime error, the skill just stops finding the rules. When touching one side of such a contract, grep the other two for the heading name in the same PR. Since #415 the generated file holds project answers only: rules that hold in every project belong in the mockup skills, and a new or changed question adds a row to the blueprint's *Question changes* table, which `update` reads (`lib/mockup-config-check.mjs`) to offer only the rows newer than the file's stamp. A heading rename is not a question row (a declined row would keep the old heading): it goes in the blueprint's *Heading renames* table, which `update` applies without asking, and the same change renames the heading in the template and both mockup skills. The same pattern applies to `doctor` (`.claude/rules/doctor.md` `## Project anchors` / `## Read-only` / `## Extra checks`).

A framework file's **name** is the same kind of contract, and it is the one that bites hardest. `${aiDir}/anti-patterns.md` is the manifest key, the `anti-patterns` blueprint's write target (`blueprints/anti-patterns.md`), the `setup` skill's destination table, and a row in two routing blueprints — and because `update` treats a missing destination as "create from source", changing the key without a migration lands an empty duplicate that every blueprint then writes to. That is what issue #55 was. Renames now travel as data: put `renamedFrom: "<old key>"` on the manifest entry and `update` migrates the file and the `.myspec.json` key. The old key is spelled as a `frameworkFiles` key (`rules/<name>` for a rule, bare for an `${aiDir}` file), so a rename may cross blocks (#473), and `lib/manifest-keys.mjs` is the one place a key resolves to its destination: the doctor, `pin-reconcile.mjs` and `update` all read it. Removals travel the same way: move the entry to the manifest `removed` block with its `dest`, and `update` deletes it. Never rename or drop a manifest key without one of these. A `files` or `rules` entry may also carry `when: {"<setting key>": <value>}`: it is installed only while each setting's effective value (`lib/myspec-config.mjs` `whenHolds`, defaults included) equals the one given, and otherwise `update` deletes it unless pinned and the doctor expects it absent (`framework-condition-off` when it lingers); `rules/visual-questions.md` is the case. Since 2.0 a `marker-merge` file's header (line 1 through the end marker) is framework-owned, so a retitle needs no migration. `.claude/state/` is the third contract: gitignored per-checkout state (`sessions/<id>.md` live logs, `sessions/<id>.tsv` session-state files (`sessions/<id>.jsonl` before #841, still read and appended to for a session that has one, deprecated and removed in v4.0.0, #842), `sessions/<id>.blobs/` file snapshots the stop gate keeps when the object store is read-only, `memory-ids.json`, `metrics/`, `slow-checks.tsv` (and `slow-checks.old.tsv`) with check durations (`lib/health-watch.sh`, its only writer and reader), `verify-stamps/` with the last `lib/verify-suite.sh` result per checkout, stop-gate R17) that hooks write and skills read by convention — `update` never touches it except for `retired-3.0/`, where the `3.0.0-plugin-hooks` migration moves a 2.x install's `.claude/hooks/` and `.claude/lib/` copies instead of deleting them, and the isolation hook pins it to the main checkout. Since 3.0 the hooks and lib run from the plugin (`hooks.json`, declared in `.claude-plugin/plugin.json`; every lib path is `${CLAUDE_PLUGIN_ROOT}/lib/…`), so no shipped content may name `.claude/hooks/<x>` or `.claude/lib/<x>` for a file the plugin ships (`lib/tests/manifest-regression.test.sh`). A skill body may write `${CLAUDE_PLUGIN_ROOT}`, which Claude Code substitutes when it loads the skill; a rule file or an aiDir document may not (nothing substitutes it there, and the Bash tool does not export it), so those name the plugin's `lib/<x>` and let the skill or the hook's block message carry the resolved path. A repository with no main checkout (a bare clone with worktrees, `--separate-git-dir`) keeps the session-state files in its git common dir, `myspec-state/sessions/`; `session_dir` in `lib/session-event.sh` names the directory either way. The session-state file holds a session's writes, verified runs, content-check passes (`checked` events), isolation decision and feature-implement state, and `lib/session-event.sh` is its only writer and reader: a hook or skill that needs one of them goes through it, never the file. Its format is one tab-separated event per line (type, `at`, `key=value` fields, a final `.`), read with POSIX awk, so it needs no jq; every query also answers for a `.jsonl` file through jq, with the same output.

## Breaking changes

RELEASING.md "Breaking changes" defines what counts. When a change you are making or proposing meets it, open or label its issue `breaking` in the next major's milestone, and mark the PR breaking: tick the PR template's *Breaking* box or use `type!:` in its title, and the `pr-labels` workflow adds the label (it also inherits `breaking` from a closed issue). On a fork's PR it cannot add labels: its run fails with a "breaking" error, and the maintainer adds the label by hand before merging. `/release` refuses a minor while a labelled PR is unreleased, so a missing label is how a break ships in a minor. A change with its own migration (`renamedFrom`, a `removed` entry) is not breaking.

## Issues

File one problem per issue, and start the title with the component it concerns, named as it is in the repo (`feature-plan: …`, `verify-before-stop: …`). `.github/ISSUE_TEMPLATE/report.md` gives the body sections. The `issue-triage` workflow reads that prefix to add `area:*` labels plus `status:needs-triage`. It runs `scripts/triage/area-labels.mjs` and makes no model call. The repo-local `/triage` skill (`.claude/skills/triage/`) then reproduces each issue on `origin/main`, dedupes it, splits bundled issues, sets type and priority, and groups ready issues into work batches by the files they touch. When an issue closes, the same workflow checks its parent tracker. If every sub-issue is closed, it puts the parent back to `status:needs-triage` (`scripts/triage/tracker-check.sh`) and never closes it itself. The repo is public and most issues are written from a session inside a consumer project, so an issue, PR or comment describes the problem against myspec and a fixture, never the project it came from: no org, repo, app, service, package or feature names, no ticket IDs, PR links, internal paths or timings, and no `claude.ai/code/session_…` footer. Use placeholders (`<app>`, `<service>`, `TICKET-1`). The 2026-10 audit found 43 issues naming private repos, codenames and roadmap items, and editing them out left the old text in GitHub's edit history. The same workflow runs `scripts/triage/redaction-check.mjs` on every new or edited issue and comment: built-in patterns for repo references, ticket IDs, session links, home paths, emails and credentials, plus the `REDACTION_DENYLIST` repo secret for names no pattern can know (keep it there, never in the tree). A hit adds `needs-redaction` and one comment; remove the label once the text is clean. PRs say `Fixes #N` for each issue they close. The `pr-labels` workflow labels every PR from a branch of this repo without a model call (`scripts/triage/pr-labels.mjs`; a fork's PR gets a read-only token, so the run only prints its labels to add by hand): `type:*` from the Conventional Commit type, `area:*` from the changed files, and the highest `P*` of the issues it closes. It only adds labels, so fix a wrong one by hand. It also warns, without failing, when a skill change has no `examples/` change and the template's Examples box is unticked, or when a `SKILL.md` description changes with no `evals/` change (`scripts/triage/pr-companions.mjs`). `.github/labels.json` defines the labels; apply changes to it with `scripts/triage/sync-labels.sh`.

## Stacked PRs

A PR based on another PR's branch merges into that branch, not main. The repo deletes a PR's head branch when the PR merges (`delete_branch_on_merge`, on since 2026-12-29), with or without `--delete-branch`. So always retarget every child before merging the parent: deleting a parent branch once closed child #253 instead of retargeting it (`maintainer/memory/procedural/P004-stacked-pr-merge.md`). The setting also deletes an unprotected long-lived branch (`feat/playbooks`, `v3`) when a PR from it merges: to keep one, protect it from deletion before the merge. Retarget with `gh api -X PATCH repos/<owner>/<repo>/pulls/<n> -f base=main` (`gh pr edit --base` fails with this repo's token), and confirm `mergeStateStatus` is `CLEAN` before merging. Merge the parent first: merging the child alone into main also lands the parent's commits unreviewed. (#108/#109, 2026-09-27.)

## Releasing

Use the repo-local `/release` skill (`.claude/skills/release/` — maintainer tooling, not shipped with the plugin); `RELEASING.md` is the authoritative reference. Pushing a tag publishes the release within a minute, so write the notes first (RELEASING.md, "Release workflow", step 9).

