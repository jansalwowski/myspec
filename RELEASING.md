# Releasing myspec

> The repo-local `/release` skill (`.claude/skills/release/` — maintainer tooling, not shipped with the plugin) automates this entire process: preflight, semver suggestion, bump, tag, notes. This document stays the authoritative reference; if the skill and this file disagree, this file wins.

## Why the version is in three places

myspec ships through two plugin manifests (Claude marketplace, Claude plugin) and is consumed by projects that read a third (`framework-files/manifest.json`). All three must agree, or one of three things breaks:

| If this is stale                          | Symptom                                                                                              |
|-------------------------------------------|------------------------------------------------------------------------------------------------------|
| `framework-files/manifest.json`           | `/myspec:update` reports "Already up to date" and ships nothing — even though new files exist        |
| `.claude-plugin/plugin.json`              | Claude reports the wrong version after `/plugin install`                                              |
| `.claude-plugin/marketplace.json`         | Claude pins to a stale git ref; users get an old snapshot                                            |

## The bump script

`scripts/bump-version.sh` updates all three in one shot. Requires `jq`.

```bash
./scripts/bump-version.sh 1.7.0
```

It:

1. Validates the X.Y.Z format
2. Warns if the working tree has uncommitted changes
3. Rewrites the three JSON files (`jq` reformats them as a side effect — consistent indentation)
4. Prints next-step commands
5. Does **not** commit, tag, or push — review the diff first

## Release workflow

1. Land all changes for the release on `main`. Release from a detached worktree of it (`git worktree add --detach <wt> origin/main`), because hooks block pull, rebase and push in the main checkout, and run the steps below there. Right after the last merge, start `scripts/macos-check.sh` there in the background, on a Mac. It runs the `lib/` and `hooks/` suites with the tools macOS ships, and no CI job does that. It remembers each suite that passed on the same files and tool versions, so the same command at release time runs only the rest (`--fresh` runs all). A failed suite stops the release. Exit 3 means that the worktree changed during the run: run it again. Off macOS it exits 2: run it on a Mac, or decide to release without it and say so in the release notes
2. Run the eval comparison (next section): `scripts/evals/release-check.sh --version X.Y.Z`. Read the report; a Sonnet regression exits 1 and stops the release (the gate), and on a failed run decide whether to retry or skip. Only on a go, record it and commit it on its own, before the bump, so the bump diff stays version files only:
   `scripts/evals/release-check.sh --record <the out dir it printed>`, then `git add quality && git commit -m "chore(quality): record vX.Y.Z eval baseline"`
3. From a clean working tree: `./scripts/bump-version.sh X.Y.Z`
4. `git diff` — review the version bumps
5. `git add -A && git commit -m "chore: bump to vX.Y.Z"`
6. **Write the release notes now**, before the tag exists — see step 9 for why. Draft from the PRs since the previous tag, and include an **Upgrading** section whenever anything under `framework-files/`, `hooks/`, or `lib/` changed.
7. `git fetch origin`; when `origin/main` moved, `git rebase origin/main` first (new shipped or `evals/` changes need step 1 and 2 again). Then `git tag vX.Y.Z`
8. The maintainer pushes: `git -C <wt> push --atomic origin HEAD:main vX.Y.Z`. Neither ref goes out when one is refused
9. Pushing the tag **auto-publishes the GitHub release** — `.github/workflows/release.yml` runs `gh release create "$TAG" --title "$TAG" --generate-notes` (plus `--prerelease` for a tag with a `-` suffix), with no `--draft`. The release is public within about a minute of the tag landing, titled with the bare tag and carrying nothing but a list of PR titles.

   **So have the notes written before you push the tag.** Between the push and your edit there is a live release that says nothing useful; for a patch that is noise, and for a major it is the version most people will read on the day.

   Enrich it with `gh release edit`, not `create` — the release already exists, so `gh release create` fails with HTTP 422:

   ```bash
   gh release view vX.Y.Z --json body --jq .body > /tmp/generated.md   # the PR links
   cat notes.md /tmp/generated.md > /tmp/final.md                      # yours first, links last
   gh release edit vX.Y.Z --title "vX.Y.Z — short theme" --notes-file /tmp/final.md
   ```

   Keep the generated "What's Changed" and "Full Changelog" lines at the bottom — they are the only per-PR attribution the release carries. If no release object exists after ~30s the workflow failed: check its run, then `gh release create vX.Y.Z --notes-file /tmp/final.md` by hand.

   To close the live window instead of racing it, add `--draft` to the workflow's `gh release create` and publish with `gh release edit --draft=false` once the notes are in. That trades a public gap for a release that does not exist until someone finishes it.

## Eval comparison

`scripts/evals/release-check.sh --version X.Y.Z` answers "does the plugin still pass its release suite?" It runs locally on the maintainer's Claude Code login (see `evals/README.md`); there is no CI job. The verdict reads the new version's results only. The previous release's scores stand next to them for information.

```mermaid
flowchart LR
  A[Run the suite on HEAD] --> B{2 or more cases failed every run,<br/>or 6 or more failed their first run?}
  B -- no --> C[passed]
  B -- yes --> D[failed: the release is blocked]
  D --> E[Run the failed cases on the previous tag]
  E --> F[Report per case: does it fail there too?]
```

1. Runs the release suite on HEAD with a Sonnet judge (`run.sh --mode full`, evals/README.md "Tiers"):
   - Sonnet runs every case once. Each `regression` case whose run failed then runs twice more (3 in all); `capability` cases stay at 1 (`runs: 1` in its `prompt.md`). This is `"adaptiveModels": ["sonnet"]` in `quality/release-check.json`, passed to `run.sh --adaptive-models`. A model not listed gets 3 runs of each regression case.
   - Haiku runs only with `--models sonnet,haiku`. Pass it when the `haiku` alias moves to a new model, or when the release rewrites skill descriptions. Haiku is report-only and takes about 5 minutes. It runs the routing cases, those tagged `trigger` or `near-miss` (`"modelTags"` in `quality/release-check.json`), 3 times per `regression` case.
   - A `capability` case runs only when its skill, fixture workspace or own files changed since the last release that ran its own check (#927), or when its files name a changed `_shared` file (evals/README.md, "Tiers"). That release is the previous tag, unless its check was skipped. After an `evals/_fixtures/` change the check builds each case's workspace with the old and the new fixtures (`workspaces.mjs`, no model call), and leaves out the cases whose workspace stayed the same. A capability case never gates. `--all-cases` runs them all: use it when the Sonnet alias moves to a new model. The check prints a line when that happened.
   - `--runs N` runs every case N times instead. With `--runs 1` a failed case gets no second chance, so 2 failed cases block.
   - The check prints a warning when the plugin was loaded from Claude Code's temp dir (`/tmp/claude-<uid>`, `/private/tmp/...` on macOS). With the same code, `spec-review-subagent` passed 7 of 20 runs from there and 10 of 10 from the system temp dir (#713). The cause is not known. Run the check from a shell with the system `$TMPDIR`. The baseline records the place as `plugin_location`.
2. Resolves each model alias to the model id it maps to today, with one tiny `claude -p` call per model (about $0.03 at most). The judge alias is resolved the same way and stored as `judge_model_id`; it costs one more call only when the judge is not one of the models. No eval result records the id the judge used, so this probe is the only source. An id that cannot be resolved is stored with the reason, never as null.
   - **With/without lift (#589).** The release suite says whether the plugin got worse. It does not say whether a newer model still needs a skill. For that, the check runs the quality cases with `run.sh --ablation with-without`, which adds a no-plugin arm to each run. The quality cases are those tagged `planted-flaw` or `artifact-contract` (`"lift"` in `quality/release-check.json`: `models`, `tags`, `runs`; today Sonnet, 12 cases, 3 runs). The trigger cases are left out: under `with-without` their skill graders do not count, so their lift says nothing about the skill. `baseline.mjs lift` stores, per case, both arms' scores and lift = mean(with) − mean(without) under `"lift"` in the baseline. The report lists every case whose lift is 0 or less ("No lift on sonnet: …"): a model that does as well without the skill. Review such a skill before you keep it. A case started with a `/myspec:` command always shows lift, because the no-plugin arm cannot run the command.
   - **Only on a model change.** The lift is about the model, so it is measured only when a lift model's resolved id differs from the id stored with the previous baseline's lift, or when that baseline has no lift (the first release after #589), or when an id is unresolved. It is also measured when the lift settings, the set of lift cases, the inputs of one of them or the grant lines of `evals/grants.txt` changed: the lift block stores the tags, the run count, each case's inputs hash and the grants hash. A lift model that `--models` leaves out is carried, never measured. Otherwise the previous lift is copied with its `measured_on` version (`baseline.mjs lift-check`). A plugin change between model changes is what the verdict covers. The cost was under $10 a model change with 7 lift cases (v3.9.0 per-case Sonnet costs, both arms, 3 runs). There are 12 now, so expect more. `--lift always` measures every release, and `--lift never` skips the step. A failed run or an unreadable result prints a warning and records no lift, so the next release measures it. It never blocks the release.
3. Gives the verdict and prints the report (`scripts/evals/compare.mjs`). Each case's stored score from the last measured release (`quality/baselines/`) stands next to the new one, with the mean change. The stored score can come from another model, another Claude Code version or an older text of the case. That is why it is not in the verdict. A `capability` case shows its last recorded score with the same inputs, fixtures, model and judge, which can be from an older release (`old score from vX.Y.Z`).
4. Stages `quality/baselines/vX.Y.Z.json` and a trend line in `<out>/staged/`. **Nothing touches `quality/` yet.** The baseline holds per-case run scores, model ids, the Claude Code version, where the plugin was loaded from, inputs hashes, tiers, cost and duration, and the with/without lift.
5. Only on a failed verdict: runs the failed cases 3 times each on the previous tag, in a temporary `git worktree` with HEAD's `evals/` copied in (same cases, old plugin). It prints one line per case. The worktree is removed, and a running eval killed, on every exit path.
   - `passes 3 of 3 on vX.Y.Z`: this release broke it. Look at what changed.
   - `fails 3 of 3 on vX.Y.Z too`: the plugin change did not break it. Look at the case, its rule text (HEAD's on both sides), the model or Claude Code. A case that tests new behavior fails here by design.
   - `passes 1 of 3 on vX.Y.Z`: the case was already unstable.
   - `did not run on vX.Y.Z`: the case is new, or its fixture needs a file that tag does not have.

   This explains the verdict and never changes it.
6. After a go decision, `release-check.sh --record <out>` copies the staged files into `quality/`. It refuses a `--case` run.

**Verdict**, per model, over its `regression` cases:

- `failed`: 2 or more cases failed every run, or 6 or more cases failed their first run.
- `insufficient-data`: fewer than 5 regression cases. It never exits 1.
- `passed`: anything else. One case that failed every run prints as a warning. Read its trace before you release (`eval-trace-fix`).
- `report-only`: the model is not in `gateModels`.

One case does not block, because it is as often a wrong test as a wrong plugin. In the 31 releases checked up to v3.22.0, one case failed every run three times: a grader error (v3.10.0), probably the plugin's location (v3.16.1) and a wrong prompt (v3.18.0). The second limit catches a broad decline, where many cases each fail sometimes.

**Evidence** for the two numbers:

- Replay: the rule fails none of those 31 releases. No release had more than 3 first runs that failed.
- `node scripts/evals/calibrate.mjs --trials 10000`, a seeded simulation of 44 cases. In it 2.6% of first runs fail, against 2.9% in the recorded releases. `scripts/tests/eval-compare.test.sh` asserts the bounds.

| Scenario | Blocked | Bound in the test |
|---|---|---|
| Nothing changed | 0.1% | ≤ 1% |
| 1 case broken | 1.1% | ≤ 5% |
| 2 cases broken | 100% | ≥ 99% |
| 10 cases pass only half of their runs | 67.9% | ≥ 55% |
| 15 cases pass only half of their runs | 93.1% | ≥ 85% |
| 20 cases pass at most 80% of their runs | 31.6% | none |

The rule counts cases, so a larger suite raises the false alarms. Run the simulation again when the suite grows a lot.

Up to v3.22.0 the verdict came from a statistical comparison with the previous release, which often had to run the previous tag again. On the recorded results of those 31 releases it blocked nothing either. It blocked the first check of v3.3.0, but only the passing second check was stored, so that one cannot be replayed. What the new rule does not see is a small drop in the score of cases that still pass: read the mean change in the report for that.

**Cost** (Sonnet, from the v3.19.0 per-case costs, 126 cases; `--models sonnet,haiku` adds about $0.50 to $0.85):

| Release | Cost |
|---|---|
| No skill changed | $5.78: the 44 `regression` cases |
| A typical release (the skills changed in v3.19.0) | $16.80: plus the 42 `capability` cases of those skills |
| Every skill changed, or `--all-cases` | $23.87 |

A failed verdict adds 3 runs of each failed case.

Over the 22 releases from v3.0.0 to v3.19.0, the skills each one changed would select $15.00 of the $23.87 on average.

The cost ceiling of each `run.sh` call is 1.5 times what every case cost when it last ran, and at least $20. The check prints it. A fixed $20 stopped the first v3.19.0 check after 99 of 126 cases, with $20.95 spent and no verdict. Set `MYSPEC_EVAL_MAX_COST_USD` to choose your own.

The check runs 8 cases at a time (`MYSPEC_EVAL_CONCURRENCY`). The same 21 cases took 92 s at 8 against 121 s at 4, and no run ended in an error (one measurement each, 2026-12-28). A full check on main after v3.19.0, with no covered skill changed, cost $6.27; its evals took 467 s against 1,872 s for v3.19.0. `--head-results <dir>` reuses a finished HEAD run on a retry.

**Skip.** `release-check.sh --version X.Y.Z --skip "<reason>"` runs nothing and records `{"version", "date", "skipped": "<reason>"}` in `quality/trend.jsonl`. Commit it the same way.

**Abort.** Before `--record`, nothing needs undoing. After `--record`, `git restore quality && git clean -fd quality` restores it. After the `chore(quality)` commit, the commit is local and ahead of `origin/main`:

1. Confirm it is the only commit ahead: `git log --oneline origin/main..HEAD`.
2. Drop it: `git reset --hard origin/main`.

The release preflight finds such a leftover commit with `git rev-list --left-right --count origin/main...HEAD`: the right count is above 0.

**Exit status:**

- 0: done. The verdict was passed or insufficient-data, the gate is off, or it was a `--case` run.
- 1: the verdict was failed with the gate on.
- 2: infrastructure error: usage limit, logged out, eval run failed, or interrupted (a run that ended in an error is retried once first, so only one that errors again counts); or a `gateModels` list that would gate nothing (below). An exit 2 says nothing about the plugin.

**The gate.** `quality/release-check.json` sets `"gate": true` (#267): a `failed` verdict exits 1 and `/release` aborts. Only the models `"gateModels"` lists get a verdict, today `["sonnet"]` (maintainer decision, 2026-10-05). Haiku's cases fail too often to block a release on: with `--models sonnet,haiku` the report and the baseline cover both models, but Haiku stays report-only. With no `gateModels` key every model that ran gates. With the gate on, a `gateModels` list that would gate nothing exits 2 instead of passing: an empty list, or an entry (matched exactly, so `Sonnet` is not `sonnet`) that `--models` does not run, checked before any eval, or that the results do not hold, checked after it. A `--case` run, `insufficient-data`, and an exit 2 never block. The same file holds `modelTags` (a model mapped to the tags a case needs one of for that model to run it; `haiku: [trigger, near-miss]`, #310); `"gate": false` returns the check to report-only.

**A release that renames or folds skills** gets a full verdict like any other. Only the scores next to it are partial: baselines name cases, so a renamed case has no old score.

## Pre-releases (beta, rc)

A large feature can ship as a pre-release from its own branch before it reaches `main`: `vX.Y.Z-beta.N` while it is built, `vX.Y.Z-rc.N` when it is feature-complete, then the normal `vX.Y.Z` from `main` after the feature branch merges.

1. Work happens on a feature branch (for example `feat/playbooks`). Sub-work branches from it and merges back through PRs whose base is the feature branch. CI runs on every PR, whatever its base. Merge `main` into the feature branch after each release on `main`.
2. On the feature branch, from a clean tree: `./scripts/bump-version.sh X.Y.Z-beta.N`. It accepts only the `-beta.N` and `-rc.N` suffixes. Commit `chore: bump to vX.Y.Z-beta.N`.
3. `git tag vX.Y.Z-beta.N` on that commit and push the branch and the tag. `release.yml` publishes a tag that contains `-` as a pre-release, so it never becomes "Latest".
4. Skip the eval comparison for a beta; run it for an rc when the rc may become the release. The `/release` skill has no pre-release mode: follow these steps by hand. Run `scripts/macos-check.sh` on a Mac before each beta or rc tag, as in step 1 of the release workflow; merge `main` into the feature branch first when the script is missing there.
5. `main` keeps its `marketplace.json`, so stable users never get the pre-release. A tester switches by replacing the marketplace with the tag (the marketplace name stays `myspec-marketplace`):

   ```bash
   claude plugin marketplace remove myspec-marketplace
   claude plugin marketplace add jansalwowski/myspec#vX.Y.Z-beta.N
   claude plugin install myspec@myspec-marketplace
   ```

   To go back, run the same commands with `jansalwowski/myspec` and no `#ref`. For a one-off check, `claude --plugin-dir <checkout>` loads a checkout for one session without installing it.
6. A project that runs `/myspec:update` on a pre-release records `frameworkVersion: X.Y.Z-beta.N`. `lib/upgrade-route.mjs` compares by the `X.Y.Z` core, so the next normal release updates it as usual.
7. When the feature is done, run `./scripts/bump-version.sh X.Y.Z` on the feature branch first, so no version file names a pre-release, then open one PR from the feature branch to `main`. Merging it any earlier would point `main`'s `marketplace.json` at the rc tag, and stable users would install the rc. The merge deletes the feature branch: retarget its open child PRs first, and protect the branch if it must survive (maintainer/conventions.md, "Stacked PRs"). After the merge, run `scripts/macos-check.sh` on `main`, then follow the release workflow above from step 6 (notes, tag `vX.Y.Z` on `main`, push).

## Versioning rules (semver)

| Bump  | When                                                                                              |
|-------|---------------------------------------------------------------------------------------------------|
| Patch | Bug fixes in skill bodies, `hooks/` or `lib/`. No new files, no change under `framework-files/`, no `.myspec.json` schema changes.   |
| Minor | New skills, new manifest entries, any change under `framework-files/`, a rewording included. Backward-compatible.                       |
| Major | Anything under "Breaking changes" below: `.myspec.json` schema, removed/renamed skills, hook and state contracts, a raised host floor, workflows requiring migration. |

## Breaking changes

A change is breaking when a consumer project that runs `/myspec:update` ends up broken or silently different, and nothing in the release fixes it for them. It is not breaking when it ships with its own migration: a manifest rename carrying `renamedFrom`, or a removal listed in the manifest `removed` block, is a minor change.

Breaking, unless a migration ships with it:

- A `.myspec.json` schema change `update` does not migrate
- A removed or renamed skill, or a renamed agent dispatch name (`myspec:<agent>`)
- A renamed or removed config-contract heading (see maintainer/conventions.md, "Config contracts")
- A changed or dropped manifest key without `renamedFrom` or a `removed` entry
- A dropped harness (Codex in 3.0, #143) or a dropped supported stack
- A workflow change that needs consumers to act, such as a new required plan field that old plans lack and a skill now rejects
- A changed hook contract: the JSON a hook reads or returns, or a renamed, removed or repurposed exported variable (`MYSPEC_SESSION_FILES`, `MYSPEC_BASE_REF`, `MYSPEC_CHECK_RUN_ID`, `MYSPEC_CHECK_WORKDIR`; the `env` section of `lib/myspec-config.schema.json`). Consumers' checks, cleanups and install steps read them. A new variable is minor.
- A changed session-state file format (`.claude/state/sessions/<sid>.tsv`, the event types and fields `lib/session-event.sh` documents): a renamed, dropped or retyped event or field. A new event or field is minor, as is a one-minor import of the old store (`docs/stop-gate.md`). A new format is minor while the old one keeps working for the sessions that have it: 3.x writes `.tsv` for a new session and keeps reading and appending to an existing `<sid>.jsonl`, which is deprecated (#841). Removing the `.jsonl` path is breaking, planned for v4.0.0 (#842).
- A renamed, dropped or retyped `verification.json` key (`checks[].paths`, `checks[].runIn`, `checks[].cleanup`, `checks[].diffCommand`, `containers`; the `verification.*` entries of the schema). A new optional key is minor (`cleanup`, `docs/verify-check-escapes.md`).
- A changed `.claude/state/` layout (maintainer/conventions.md, "Config contracts"): a moved or renamed `sessions/<sid>.md`, `sessions/<sid>.tsv` (or the deprecated `sessions/<sid>.jsonl`) or `memory-ids.json`, which the hooks of a session open across the upgrade still write at the old path.
- A changed framework-file marker (`<!-- myspec:framework-start -->`/`-end`, `<!-- BEGIN myspec:paths -->`/`END`) or a moved `${aiDir}` directory (`features/`, `memory/`, `ideas/`). The 2.0 move of live session logs out of `${aiDir}/memory/sessions/active/` was major for this reason (`docs/upgrading-to-2.0.md`).
- A raised host floor: the minimum Claude Code or git version the plugin runs on, as README.md states it. Declaring a floor where none was stated is not breaking; raising one is.
- A changed always-loaded rule file (`framework-files/rules/` without `paths:`) when a consumer's pin of it would then do the opposite of what it was set for: the 2.0 trim shrank four rules "for the always-loaded context budget", the reason consumers had pinned them, and `update` never writes over a pin, so the pinned copy was now the larger one (`maintainer/research/myspec-2.0-breaking-changes.md`, change 4). A new always-loaded rule file is minor, and so is a rewording that leaves routing and size alone.

**Retirement stubs.** A removed or renamed skill leaves a stub at the old name (`skills/<old>/SKILL.md` with `disable-model-invocation: true`, "Retired in myspec X.Y" in its description and a "Remove this stub" rule) that names the replacement and stops; plugins have no alias mechanism. A stub ships for one minor cycle after the release that retired it and is deleted in the next: retired in X.Y, it ships through X.(Y+1).*, and X.(Y+2).0 ships without it. `scripts/overdue-stubs.sh --version <X.Y.Z>` lists every stub as `shipping`, `due` or `overdue` against that version and exits 1 while one is overdue; `/release` runs it as its stub gate (Step 2, beside the breaking gate), against the last tag with the minor bumped, and refuses a minor while any is overdue. A patch is never refused for a stub, so a maintenance branch can ship fixes while a stub waits for the next major. The 2.0 stubs shipped for eleven minors because nothing checked (#267).

**Tracking.** Every candidate gets an issue with the `breaking` label, in the next major's milestone (currently [v4.0.0](https://github.com/jansalwowski/myspec/milestone/2)). That milestone is the major's roadmap; do not keep one anywhere else. A PR that lands a breaking change carries the `breaking` label too, which is what the release gate reads.

**Gate.** `/release` lists merged PRs carrying `breaking` since the last tag and refuses a minor or patch bump while any exist. Only PRs whose merge commit is an ancestor of HEAD count: once a major's integration branch exists, a breaking PR merged there is listed by `gh pr list` while a 2.x patch is cut from `main`, and is ignored as "merged elsewhere". Those PRs are either released in the major or have the label removed with a comment saying why they are not breaking.

**Upgrade base.** A major upgrades only from the last minor of the previous major: 2.0 from 1.28, 3.0 from 2.12. `update` refuses an older `frameworkVersion` and tells the user to run that minor's `update` first (check out its tag, start Claude with `--plugin-dir` at the checkout, run `/myspec:update`, return). Every consumer therefore reaches the major with the previous line's migrations, renames and removals already applied, so the major deletes each one-shot migration, `renamedFrom` and `removed` entry the floor minor already carried. Keep only what the floor minor itself still needs on its first major `update`. The manifest's `upgradeFrom` holds the floor and is set by hand when the major is cut; `lib/tests/manifest-regression.test.sh` fails on a migration or `removed` entry dated at or below it. When cutting the major, move the old `upgradeFrom` onto the end of `upgradeChain` (the earlier majors' floors, oldest first): `lib/upgrade-route.mjs` reads both so the refusal names every release a project must update through, not just the next one.

**Cutting the major.** Write `maintainer/research/myspec-<N>.0-breaking-changes.md` and `docs/upgrading-to-<N>.0.md` from the milestone, as `maintainer/research/myspec-2.0-breaking-changes.md` and `docs/upgrading-to-2.0.md` were for 2.0.

## When in doubt

The single most consequential field is `frameworkVersion` in `framework-files/manifest.json` — that's what gates whether existing consumer projects see new framework files via `/myspec:update`. If you touched anything under `framework-files/`, the version must bump (minor at minimum, a rewording included), and the script must run.
