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

`scripts/evals/release-check.sh --version X.Y.Z` answers "did this release make the plugin worse than the last one?" It runs locally on the maintainer's Claude Code login (see `evals/README.md`); there is no CI job.

1. Hashes the workspace each case's fixture builds (`workspaces.mjs`, no model call). After an `evals/_fixtures/` change it builds them with the old fixtures too, to leave out the capability cases whose workspace stayed the same. Then it runs the release suite on HEAD with a Sonnet judge (`run.sh --mode full`, evals/README.md "Tiers"):
   - Sonnet runs every case once. Each `regression` case whose run failed then runs twice more (3 in all); `capability` cases stay at 1 (`runs: 1` in its `prompt.md`). This is `"adaptiveModels": ["sonnet"]` in `quality/release-check.json`, passed to `run.sh --adaptive-models`. The previous tag's re-run is adaptive the same way. A model not listed gets 3 runs of each regression case.
   - Haiku runs only with `--models sonnet,haiku`. Pass it when the `haiku` alias moves to a new model, or when the release rewrites skill descriptions. Haiku is report-only, took about 5 minutes a release, and gave no `regressed` verdict in 31 compared releases. It runs the routing cases, those tagged `trigger` or `near-miss` (`"modelTags"` in `quality/release-check.json`), 3 times per `regression` case. When the previous baseline has no Haiku results, the previous tag runs them too, for about 5 more minutes and $0.50.
   - A `capability` case runs only when its skill, fixture workspace or own files changed since the last release that ran its own check (#927), or when its files name a changed `_shared` file (evals/README.md, "Tiers"). That release is the previous tag, unless its check was skipped. It never gates. `--all-cases` runs them all: use it when the Sonnet alias moves to a new model. The check prints a line when that happened.
   - `--runs N` runs every case N times instead.
2. Resolves each model alias to the model id it maps to today, with one tiny `claude -p` call per model (about $0.03 at most). The judge alias is resolved the same way and stored as `judge_model_id`; it costs one more call only when the judge is not one of the models. No eval result records the id the judge used, so this probe is the only source. An id that cannot be resolved is stored with the reason, never as null.
   - **With/without lift (#589).** The release suite says whether the plugin got worse. It does not say whether a newer model still needs a skill. For that, the check runs the quality cases with `run.sh --ablation with-without`, which adds a no-plugin arm to each run. The quality cases are those tagged `planted-flaw` or `artifact-contract` (`"lift"` in `quality/release-check.json`: `models`, `tags`, `runs`; today Sonnet, 12 cases, 3 runs). The trigger cases are left out: under `with-without` their skill graders do not count, so their lift says nothing about the skill. `baseline.mjs lift` stores, per case, both arms' scores and lift = mean(with) − mean(without) under `"lift"` in the baseline. The report lists every case whose lift is 0 or less ("No lift on sonnet: …"): a model that does as well without the skill. Review such a skill before you keep it. A case started with a `/myspec:` command always shows lift, because the no-plugin arm cannot run the command.
   - **Only on a model change.** The lift is about the model, so it is measured only when a lift model's resolved id differs from the id stored with the previous baseline's lift, or when that baseline has no lift (the first release after #589), or when an id is unresolved. It is also measured when the lift settings, the set of lift cases, the inputs of one of them or the grant lines of `evals/grants.txt` changed: the lift block stores the tags, the run count, each case's inputs hash and the grants hash. A lift model that `--models` leaves out is carried, never measured. Otherwise the previous lift is copied with its `measured_on` version (`baseline.mjs lift-check`). A plugin change between model changes is what step 4 measures. The cost was under $10 a model change with 7 lift cases (v3.9.0 per-case Sonnet costs, both arms, 3 runs). There are 12 now, so expect more. `--lift always` measures every release, and `--lift never` skips the step. A failed run or an unreadable result prints a warning and records no lift, so the next release measures it. It never blocks the release.
3. Gets the previous release's scores from `quality/baselines/v<prev>.json` where they still hold. Otherwise it re-runs the previous tag in a temporary `git worktree` with HEAD's `evals/` copied in (same cases, same run counts, same `modelTags`, old plugin). The worktree is removed, and a running eval killed, on every exit path.
   - **Whole suite** when the file is missing or the Claude Code major.minor version differs. A patch release reuses the baseline; `--cc-match exact` re-runs on any version change. Measured before relaxing it: a CLI patch (2.1.284 → 2.1.292) made v2.9.0 through v3.0.0 re-run their previous tag, which gives six paired re-runs of v2.8.0–v2.12.0. Across those re-runs, the same plugin on the new patch moved 0 of 110 Sonnet case pairs and 0 of 110 Haiku pairs by 0.34 or more (mean change −0.004 and −0.008), so none would have changed a verdict. Each re-run doubled the release's cost. The baseline is re-recorded every release, so a reused baseline is at most one release behind the CLI.
   - **Whole suite** when the tool grants in `evals/grants.txt` differ (#723). One `claude plugin eval` call gives every case every grant, so a grant change can move any case. The hash covers the grant lines only, so a comment edit re-runs nothing. A baseline recorded before #723 has no grants hash, so the first release check after it re-runs the whole suite once.
   - **Whole suite** when both baselines record a `plugin_location` and the two differ (#713). The value is `claude-tmp` when `$TMPDIR` is under Claude Code's temp dir (`/tmp/claude-<uid>`, `/private/tmp/...` on macOS) and `other` otherwise. Both sides load the plugin from under `$TMPDIR`. With the same code, `spec-review-subagent` passed 7 of 20 runs from Claude Code's temp dir and 10 of 10 from the system temp dir. The cause is not known. The check prints a warning when it runs from Claude Code's temp dir: run it from a shell with the system `$TMPDIR`. `run.sh` writes the resolved plugin path to `plugin-dir` in its results directory, so `--head-results` records where those results were loaded from. A re-run that keeps stored results from the other place records `mixed`, which the next check never reuses. A baseline from before #713 has no value and is reused.
   - **One model** when the baseline has no results for it, its resolved id differs, or the id is unresolved now or in the baseline.
   - **Every model** when the judge alias or its resolved id differs, or the id is unresolved now or in the baseline: the judge scores every model. A baseline recorded before #590 has no judge id. With the same alias it is reused with the note "judge id not recorded in the baseline", not re-run whole, and the next baseline records the id. A re-run that keeps stored results keeps the stored judge fields with them.
   - **One case** when its inputs changed or it is new. The baseline stores, per case, a hash of `evals/<case>/` with `case.yaml`'s generated project-instructions block left out. A baseline recorded before #310 has only whole-directory hashes, and those are compared instead. A `manual` or `capability` case is never re-run, here or in a whole-suite re-run: it is report-only, so its re-run could not change the verdict (#714, #927). Nor is a case HEAD did not run (#715).
   - **After an `evals/_fixtures/` change**, one case when the workspace its fixture builds changed. The check builds every case's workspace from the previous tag's plugin with HEAD's fixtures and compares its hash with the stored one. The hash covers every file, the branch and the tree and subject of each commit, with commit ids masked, and the fixtures run with a fixed clock. Both sides use the plugin version from before the previous release's bump. A comment-only edit to `lib.sh`, or a helper no case's output depends on, re-runs nothing. A baseline without workspace hashes (before #310) still re-runs the whole suite.
4. Compares the two case by case (`scripts/evals/compare.mjs`) and prints the report. It covers:
   - the mean paired score delta, with a paired-bootstrap 95% CI (seeded, 10,000 resamples)
   - a sign test
   - pass@k and pass^k (k is the run count of the paired regression cases)
   - flaky cases
   - cases present in only one set (listed, left out of the statistics)

   A capability case is compared with its last recorded score, which can be from an older release than the previous one (`old score from vX.Y.Z`). The score counts only when the case's files, its shared fixtures (`evals/_fixtures/`), the model and the judge were the same. Otherwise the case has no old score and is listed as only in new.
5. Stages `quality/baselines/vX.Y.Z.json`, the re-run previous baseline (if any) and a trend line in `<out>/staged/`. **Nothing touches `quality/` yet.** The baseline holds per-case run scores, model ids, the Claude Code version, where the plugin was loaded from, case and inputs hashes, the grants hash, tiers, fixture workspace hashes, cost and duration, and the with/without lift.
6. After a go decision, `release-check.sh --record <out>` copies the staged files into `quality/`. It refuses a `--case` run.

**Verdict**, per model, over the paired `regression` cases. `capability` cases (the new side's tiers, stored in the baseline) are listed with their scores and any drop as a report-only warning, and stay out of every number below.

A case **regressed** when either:

- it passed every run in the baseline and now passes none, or
- its mean score fell by at least 0.67.

The model verdict is then:

- `regressed`: at least 2 cases regressed, or the CI lies entirely below 0 **and** the sign test gives p ≤ 0.05.
  - A CI whose upper bound is exactly 0 does not count as below 0. That happens when every case that moved went down and the rest tied, and the per-case rule covers those drops.
- `insufficient-data`: fewer than 5 paired cases. There is no verdict, and it never exits 1.
- `improved`: the CI lies entirely above 0 and no case regressed.
- `no-change`: anything else. A single regressed case prints as a warning.

The release verdict is the worst model's.

**Calibration**, the evidence needed before `"gate": true`. `node scripts/evals/calibrate.mjs --trials 1500` runs a seeded Monte Carlo over 15 cases with 3 runs each. `scripts/tests/eval-compare.test.sh` asserts these bounds (1000 trials).

| Scenario | "regressed" rate | Bound in the test |
|---|---|---|
| Sonnet-like A/A (12 stable, 1 flaky, 2 capability cases) | 0.0% | ≤ 5% |
| Sonnet-like A/A with 3 flaky cases | 0.0% | ≤ 5% |
| Haiku-like A/A (graders 0.55–0.95) | 2.0% | ≤ 5% |
| Haiku-like A/A (graders 0.45–0.80) | 1.7% | ≤ 5% |
| Sonnet, 1 stable case broken | 0.3% | reported as a warning |
| Sonnet, 2 stable cases broken | 91.3% | ≥ 80% |
| Sonnet, 3 stable cases broken | 99.5% | ≥ 95% |
| Haiku, 2 cases broken | 36.8% | ≥ 25% |
| Haiku, 3 cases broken | 55.7% | ≥ 40% |
| Adaptive Sonnet A/A | 0.0% | ≤ 5% |
| Adaptive Sonnet A/A with 3 flaky cases | 0.0% | ≤ 5% |
| Adaptive Sonnet A/A with 5 flaky cases (graders 0.90) | 0.3% | ≤ 5% |
| Adaptive Sonnet, 1 stable case broken | 0.1% | reported as a warning |
| Adaptive Sonnet, 2 stable cases broken | 96.8% | ≥ 80% |
| Adaptive Sonnet, 3 stable cases broken | 100.0% | ≥ 95% |
| First adaptive release (3-run baseline) A/A | 0.0% | ≤ 5% |
| First adaptive release, 2 stable cases broken | 91.1% | ≥ 80% |

**Adaptive runs** (2026-10-08): the "Adaptive" rows have both sides adaptive. Adaptive runs need the per-case rule to treat a single passing baseline run as stable (`minStableRuns: 1`). With the old two-run minimum, two adaptive sides caught 2 broken cases 0% of the time. The relaxed rule changes nothing for 3-run sides. It is not used for Haiku: with 1-run baselines it raised Haiku-like A/A false alarms to 25–42%, because a lucky single pass then looks stable. Replaying the seven stored release comparisons (v2.8.0 → v3.1.0) on the runs an adaptive suite would have kept gave the same verdict in all seven, with 171 Sonnet runs instead of 415 (−59%). One more single case (`feature-implement-dispatch`, flaky) printed as a warning.

"Broken" means the case fails one grader on every run, the way a skill that stopped triggering would. The previous rule (a CI below 0, or pass^3 dropping by more than 0.10) cried regression in 8–17% of A/A trials per model. Haiku's cases are too noisy to catch one or two broken cases reliably, so the gate (below) does not block on a Haiku `regressed`, and a Haiku pass is only a signal. These rates were checked against five recorded releases before the gate went on (2.8.0–2.11.0 in `quality/trend.jsonl`: one `improved`, four `no-change`, no false regression).

**Reused results and pairing.** Two of the rules above keep stored results where an earlier version re-ran the case (#310):

- A regenerated project-instructions block alone, which every `framework-files/rules/` edit causes in every case that carries the block. The stored result ran the previous plugin with its own rule text; HEAD runs with the new text. That compares the two releases as shipped, but the rule change and the plugin change are no longer told apart, and a re-run case still sees HEAD's rules on both sides (evals/README.md, "Project instructions").
- A `_fixtures/` change whose workspaces hash the same. The stored result ran on an identical workspace, so only the session differs, as with any reuse. The hash sees files and git history, not the environment a fixture ran in.

**Cost** (Sonnet, from the v3.19.0 per-case costs, 126 cases; `--models sonnet,haiku` adds about $0.50 to $0.85 a side):

| Side | Before #927 | Now |
|---|---|---|
| HEAD, no skill changed | $23.87 | $5.78: the 44 `regression` cases |
| HEAD, a typical release (the skills changed in v3.19.0) | $23.87 | $16.80: plus the 42 `capability` cases of those skills |
| HEAD, every skill changed, or `--all-cases` | $23.87 | $23.87 |
| Previous tag, whole suite | $23.87 | $5.78 |
| Previous tag, reused | each changed case | each changed `regression` case |

Over the 22 releases from v3.0.0 to v3.19.0, the skills each one changed would select $15.00 of the $23.87 on average.

The cost ceiling of each `run.sh` call is 1.5 times what every case cost when it last ran, and at least $20. The check prints it. A fixed $20 stopped the first v3.19.0 check after 99 of 126 cases, with $20.95 spent and no verdict. Set `MYSPEC_EVAL_MAX_COST_USD` to choose your own.

The check runs 8 cases at a time (`MYSPEC_EVAL_CONCURRENCY`). The same 21 cases took 92 s at 8 against 121 s at 4, and no run ended in an error (one measurement each, 2026-12-28). A full check on main after v3.19.0, with no covered skill changed, cost $6.27; its evals took 467 s against 1,872 s for v3.19.0. `--head-results <dir>` reuses a finished HEAD run on a retry.

**Skip.** `release-check.sh --version X.Y.Z --skip "<reason>"` runs nothing and records `{"version", "date", "skipped": "<reason>"}` in `quality/trend.jsonl`. Commit it the same way.

**Abort.** Before `--record`, nothing needs undoing. After `--record`, `git restore quality && git clean -fd quality` restores it. After the `chore(quality)` commit, the commit is local and ahead of `origin/main`:

1. Confirm it is the only commit ahead: `git log --oneline origin/main..HEAD`.
2. Drop it: `git reset --hard origin/main`.

The release preflight finds such a leftover commit with `git rev-list --left-right --count origin/main...HEAD`: the right count is above 0.

**Exit status:**

- 0: done. The run was report-only, not regressed, insufficient-data, or a `--case` run.
- 1: a model in `gateModels` regressed with the gate on.
- 2: infrastructure error: usage limit, logged out, eval run failed, or interrupted (a run that ended in an error is retried once first, so only one that errors again counts); or a `gateModels` list that would gate nothing (below). An exit 2 says nothing about the plugin.

**The gate.** `quality/release-check.json` sets `"gate": true` (#267): a `regressed` release verdict exits 1 and `/release` aborts; the maintainer no longer decides. It was report-only until five recorded releases (2.8.0–2.11.0 in `quality/trend.jsonl`) showed no false regression against the calibration above. It blocks only on the models `"gateModels"` lists, `["sonnet"]` (maintainer decision, 2026-10-05): with `--models sonnet,haiku` the report and the baseline cover both models, but a Haiku-only `regressed` prints a report-only warning and exits 0. A Haiku verdict says too little to block a release on: its pass catches 2 broken cases only 37% of the time, so read its column as a signal. With no `gateModels` key every model that ran gates. With the gate on, a `gateModels` list that would gate nothing exits 2 instead of passing: an empty list, or an entry (matched exactly, so `Sonnet` is not `sonnet`) that `--models` does not run, checked before any eval, or that the comparison does not hold, checked after it. A `--case` run, `insufficient-data`, and an exit 2 never block. The same file holds `seed`, `resamples` and `modelTags` (a model mapped to the tags a case needs one of for that model to run it; `haiku: [trigger, near-miss]`, #310); `"gate": false` returns the check to report-only.

**A release that renames or folds skills** compares only partially, by construction: the baseline keys cases by name and stores a content hash per case, and selection uses `skill:<name>` tags, so every case whose directory or tags changed with the rename re-runs on the previous tag against HEAD's `evals/` (an old plugin without the new skill), and cases present in only one set are listed and left out of the statistics. Read such a report for the unchanged cases only, and expect `insufficient-data` on a large rename. The release records itself as the new baseline (`--record` as usual), and its notes say so, so the next release compares against a complete one.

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
