---
name: "release"
description: "Use when cutting a new version of the myspec plugin — semver bump, tag, push, release notes. Repo-local maintainer skill (not shipped with the plugin). Keywords: release, publish version, cut a release, bump version, tag version, ship release. Do NOT use for merging PRs."
---

# Release

Cut a myspec release from `main`. Repo-local maintainer skill — lives in `.claude/skills/`, deliberately not shipped in the plugin (useless in consumer projects). Automates the process in `RELEASING.md` — the three version files must stay in lockstep, and the tag-push automation (not `gh release create`) produces the release.

**Announce at start:** "Preparing a myspec release."

## Prerequisites

- Working in the myspec framework repo: `framework-files/manifest.json` and `scripts/bump-version.sh` exist at repo root. If not → stop; this skill releases the framework itself. Consuming projects pull framework changes with `/myspec:update`.
- `gh` CLI authenticated, `jq` installed.
- A stable version. For a `-beta.N` or `-rc.N`, stop and follow RELEASING.md "Pre-releases" by hand.

## Workflow

### Step 1: Preflight

Release from a detached worktree, never from the main checkout: hooks block pull, rebase and push there. `git fetch origin`, then `git worktree add --detach <repo root>/.claude/worktrees/release origin/main` (when it exists already: `git merge --ff-only origin/main` in it). Run every later command inside it (`<wt>` below; write the path literally, shell variables do not survive between Bash calls).

Run all checks; any failure → report it and stop (fix first, never release around a failure):

1. Clean tree (`git status --porcelain` empty) and level with origin: `git rev-list --left-right --count origin/main...HEAD` prints `0	0`. A release worktree left by an earlier run with a right count above 0 holds an aborted release: show `git log --oneline origin/main..HEAD` and resolve it (Step 3's Abort) first.
2. Hooks parse: `bash -n` every `hooks/*.sh`.
3. The test run of this commit succeeded: `gh run list --workflow test.yml --branch main --limit 1 --json headSha,status,conclusion` shows `success` and its `headSha` is HEAD. Other workflows also run on main, so never drop `--workflow`. Still running: wait for it. No run for HEAD, or not green: show it and ask for explicit confirmation before continuing.
4. macOS: `scripts/macos-check.sh` exits 0. No CI job runs the suites with Apple's tools. Run it in the background: it can outlast a 10-minute tool timeout. Suites that passed on the same files are not run again, so start it right after the last merge to `main`, before the release itself. Exit 1: a suite failed twice, the second time on its own; stop. Exit 3: a merge or an edit changed the worktree during the run, so nothing is proven: run it again. Exit 2 (not a Mac): nothing was checked; call `AskUserQuestion`: stop, or release without a macOS check and say so in the release notes.

### Step 2: Determine the Version

1. Last tag: `git describe --tags --abbrev=0 --exclude '*-*'` (a merged feature branch brings its `-rc.N` tags along). Commits since: `git log {last_tag}..HEAD --oneline`.
2. **No-op guard:** check the shipped surfaces for changes — `git diff --stat {last_tag}..HEAD -- framework-files skills agents workflows hooks hooks.json lib .claude-plugin scaffolding templates blueprints`. If empty, nothing consumers can receive has changed: report "nothing to release since {last_tag} — all changes are repo-meta (docs, CI, repo-local tooling)" and stop. Only continue past this with explicit user confirmation.
3. **Breaking gate:** list merged PRs labelled `breaking` since the last tag: `gh pr list --state merged --label breaking --search "merged:>=$(git log -1 --format=%cI {last_tag})" --json number,title,url,mergeCommit,baseRefName`. No `--base main`: a stacked PR keeps its parent branch as base after the parent merges, so that filter drops it (#110). It must exit 0; a non-zero exit is a failed check, never "no breaking PRs" — stop and report. Then keep only the PRs in this history, after a `git fetch origin` so their merge commits are local. A PR is in this history when `git merge-base --is-ancestor {mergeCommit.oid} HEAD` exits 0, or, when it exits 1 or 128 and `baseRefName` is not `main`, when the PR that merged its base branch is (`gh pr list --state merged --head {baseRefName} --json mergeCommit,baseRefName`, same test, repeated up a deeper stack): a squash-merged parent leaves the child's merge commit on a branch that is never an ancestor of `main`. Exit 128 (`Not a valid commit name`) means the commit is on no branch of origin, not a failed check: merging a stacked child's parent deletes the branch that held it, so the base-branch test decides. Drop the rest and print them as "merged elsewhere, ignored" (a PR merged into the next major's integration branch, such as `v3`, is listed while a 2.x patch is cut from `main`). A non-empty remaining list means the release is **major**; minor and patch are not offered. To ship a minor anyway, the user removes the label from each listed PR with a comment saying why it is not breaking (RELEASING.md "Breaking changes"), then re-run the breaking gate.
4. **Stub gate:** `scripts/overdue-stubs.sh --version {last_tag with the minor bumped and patch 0}` — always that version, whatever bump is chosen, because its verdict only ever gates a minor. It lists every retirement stub (`skills/*/SKILL.md` with `disable-model-invocation: true` and "Retired in myspec X.Y" in its description) as `shipping`, `due` or `overdue` against that version, and exits 1 while one is overdue (retired two or more minors ago, or in an older major; RELEASING.md "Retirement stubs"). Exit 2 is a failed check (a stub with no readable retirement version) — stop and report. With an overdue stub, a **minor is not offered**; the stubs are deleted first (their own PR) or the release is a major. A **patch is never refused** for a stub — a maintenance branch must not wait on a stub scheduled for the next major. Show `due` stubs as a reminder that the next minor deletes them.
5. Suggest a bump from the RELEASING.md semver table and its "Breaking changes" definition: a breaking change (the breaking-gate list, or one the commits show without a label, which you flag to the user) → **major**; new skills, new framework files, new manifest entries, or any change under `framework-files/` → **minor**; body-only bug fixes → **patch**.
6. Call `AskUserQuestion` with the suggested version first, marked `(Recommended)`, plus the other bump levels the breaking and stub gates allow. Wait for the choice. For a major, also list the open issues still in its milestone (`gh issue list --milestone v{X}.0.0 --state open`) and confirm they are deferred to a later major or done.

### Step 3: Eval Comparison

`scripts/evals/release-check.sh` runs the release suite on HEAD (Sonnet, adaptive: every regression case once, plus 2 more runs when that run failed, and each capability case whose skill, fixture workspace or own files changed since the previous tag, or that names a changed `_shared` file, once; Sonnet judge) and compares it case by case with the previous release. Every run is a real model call on the maintainer's login, so state the cost before starting. The suite grows every release, so take the figures from the previous release's baseline, which records each case's spend, not from a remembered number. `node scripts/evals/baseline.mjs estimate --dir quality/baselines --evals-dir evals --models sonnet` prints what every case together cost when it last ran. HEAD's spend is at most that, and less when only some skills changed. Pass `--all-cases` when the Sonnet alias moved to a new model since the previous release. Pass `--models sonnet,haiku` when the Haiku alias did, or when this release rewrites skill descriptions.

| Situation | Spend | Time |
|---|---|---|
| Stored baseline for the previous tag is reused (the usual case: a Claude Code patch release does not re-run it) | at most the estimate, plus each regression case re-run on the previous tag at its `cost_usd` in the baseline | the previous check's time |
| One model re-runs on the previous tag (its resolved model id changed, or the baseline has no results for it) | plus that model's regression cases (Sonnet: about 6 USD in v3.19.0) | plus about a third |
| `--models sonnet,haiku` | plus about 0.50 to 0.85 USD, twice when the previous baseline has no Haiku results | plus about 5 minutes, or 10 |
| The previous tag's whole suite is re-run (a Claude Code major.minor change, or no stored baseline) | plus every regression case (about 6 USD in v3.19.0) | plus about a third |

Each failed Sonnet regression run adds 2 retries of that case, and each run that ended in an error is run once more. The script prints which applies (`baseline REUSE …`, `RERUN <model> <reason>`, `RERUN-CASE <case> <reason>`, `WORKSPACES …`). RELEASING.md lists the rules: a Claude Code major.minor change (`--cc-match exact`: any version change), a changed `evals/grants.txt` or a changed or unresolved model id re-runs the suite; a regression case whose inputs (project-instructions block aside) or fixture workspace changed re-runs only that case. Capability cases never re-run on the previous tag. The check writes nothing to `quality/`; it stages files in its output directory.

1. Tell the maintainer the estimate. If they choose to skip (quota, outage, docs-only release), run `scripts/evals/release-check.sh --version {X.Y.Z} --skip "<reason>"`, which records the reason in `quality/trend.jsonl`, and go to item 5.
2. Run `scripts/evals/release-check.sh --version {X.Y.Z} --out <repo root>/.eval-results/v{X.Y.Z}-<UTC time>` in the background. The absolute `--out` in the main checkout keeps the paid results when the release worktree is removed. The run can outlast a 10-minute tool timeout. Wait for it to exit, then show the comparison report and note the output directory it printed (`release-check: output in <out>`).
3. Act on the exit status, not on the output alone:
   - **0, verdict improved, no-change or insufficient-data:** go to item 4. Show any `warning:` line (a single regressed case).
   - **0 with `WARNING: REGRESSED on <models>; report-only`** (a model not in `"gateModels"`, Haiku, regressed and no gating model did): show that model's reasons as a signal and go to item 4; it does not block.
   - **0 with `REGRESSED; report-only`** (only when `"gate": false` was set by hand): show the regressed models, their reasons, and the REGRESSED column. Call `AskUserQuestion`: continue the release, or stop to investigate. On stop, go to Abort.
   - **1** (a model in `"gateModels"`, Sonnet, regressed; `"gate": true` in `quality/release-check.json` is the standing setting): stop and go to Abort. The release does not go out on a gating model's regression while the gate is on.
   - **2 with `gateModels is empty` or `gateModels lists <model>`** (the gate would block on nothing): show the line, fix `quality/release-check.json` or `--models` with the maintainer, and re-run. Never skip the check over it.
   - **2** (infrastructure error: usage limit, logged out, run failed, interrupted, or a run that errored again on its retry): show the last lines it printed. Call `AskUserQuestion`: retry, skip with a reason (item 1), or stop. When HEAD's run finished, retry with `--head-results <out>/head` so it is not paid for twice.
4. On a go: `scripts/evals/release-check.sh --record <out>` copies the staged baselines and trend line into `quality/`.
5. Commit them before the bump: `git add quality && git commit -m "chore(quality): record v{X.Y.Z} eval baseline"`. This keeps the bump diff to version files only.

**Abort**, whenever the release stops after this step:

- Before `--record`, `quality/` is untouched and there is nothing to undo.
- Recorded but not committed: `git restore quality && git clean -fd quality`.
- Committed: the commit is local and ahead of `origin/main`. Show `git log --oneline origin/main..HEAD`. If it lists only the `chore(quality)` commit, run `git reset --hard origin/main`. Otherwise stop and ask.

Then remove the release worktree: `git worktree remove <wt>` from the main checkout.

### Step 4: Bump and Commit

1. `./scripts/bump-version.sh {X.Y.Z}`
2. Show `git diff` — the only changes must be version fields (and the marketplace `ref`) in the three files. Anything else → stop and investigate.
3. `git add -A && git commit -m "chore: bump to v{X.Y.Z}"`

### Step 5: Write the Notes

Pushing the tag publishes the release within about a minute, with only PR titles in it, so the notes come first.

1. Draft highlights from the commits/PRs since the previous tag — group by fixes / features / docs. If anything under `framework-files/`, `hooks/`, or `lib/` changed, include an **Upgrading** section telling consumers to run `/myspec:update`.
2. Show the notes; accept-or-edit **before** the tag is pushed.

### Step 6: Tag, Push, Publish

1. `git fetch origin`. When `origin/main` moved, show `git log --oneline HEAD..origin/main` and `git rebase origin/main`. New commits that touch the shipped surfaces of Step 2 or `evals/` were not checked: drop the release commits with `git reset --hard origin/main` (they are only the `chore(quality)` and bump commits; anything else, stop and ask) and go back to Step 1. Keep the notes draft. Otherwise wait for their test run (Step 1, item 3, against `origin/main`) and mention them.
2. `git tag v{X.Y.Z}`. A tag set before a rebase points at the old commit: delete it and tag again.
3. Ask the maintainer to run `! git -C <wt> push --atomic origin HEAD:main v{X.Y.Z}`. Agents do not push `main`. `--atomic` pushes neither ref when one is refused; then repeat from item 1.
4. Poll `gh release view v{X.Y.Z}` (retry over ~30s) until the release object exists. The workflow created it, so `gh release create` fails with HTTP 422.
5. Append the generated body to yours, then land both:
   ```bash
   gh release view v{X.Y.Z} --json body --jq .body > /tmp/generated.md
   cat /tmp/notes.md /tmp/generated.md > /tmp/final.md
   gh release edit v{X.Y.Z} --title "v{X.Y.Z} — {short theme}" --notes-file /tmp/final.md
   ```
   Keep the "What's Changed" PR links and "Full Changelog" line at the bottom — they are the only per-PR attribution the release carries.
6. If no release object appears after ~30s the workflow failed: check its run, then `gh release create v{X.Y.Z} --notes-file /tmp/final.md` by hand.

### Step 7: Verify

- `gh release view v{X.Y.Z}` shows the enriched notes.
- All three version files report `{X.Y.Z}`: `grep -r '"version"\|frameworkVersion\|"ref"' framework-files/manifest.json .claude-plugin/plugin.json .claude-plugin/marketplace.json`.
- After `git fetch origin`, `git rev-parse origin/main 'v{X.Y.Z}^{commit}'` prints one id twice.
- Remove the release worktree: `git worktree remove <wt>` from the main checkout.

## Rules

- Never release anything but `origin/main` plus the release commits, or with a dirty tree — the tag must point at what CI validated.
- Never hand-edit the three version files; only `scripts/bump-version.sh` writes them.
- Show the bump diff and the notes draft before committing/publishing — no silent releases.
- Never release on a regressed or failed eval check without the user's explicit go-ahead, and never on a regressed verdict while the gate is on.
- The Upgrading note is required whenever `framework-files/` changed since the last tag: that is what gates `/myspec:update` for every consumer.

## Verification Checklist

- [ ] Preflight fully passed (release worktree at `origin/main`, clean, hooks parse, HEAD's test run green or explicitly overridden, `scripts/macos-check.sh` exit 0 or its absence confirmed by the user)
- [ ] Breaking gate ran (exit 0): no `breaking` PRs in HEAD's history since the last tag (those merged elsewhere printed as ignored), or the release is major
- [ ] Stub gate ran (exit 0 or 1, never 2): no overdue retirement stub, or the release is a patch or a major
- [ ] Version confirmed by the user against the semver table
- [ ] Eval comparison ran or a skip was recorded with its reason; a regressed or failed run was confirmed by the user before `--record`; `quality/` committed as `chore(quality): record v{X.Y.Z} eval baseline` before the bump
- [ ] Bump diff contained only the three version files; committed as `chore: bump to v{X.Y.Z}`
- [ ] Notes written and approved **before** the tag was pushed
- [ ] Notes landed via `gh release edit` (the tag auto-publishes; `create` only as a fallback if the workflow failed)
- [ ] Release page shows enriched notes with PR links preserved; Upgrading section present if framework-files changed
- [ ] The tag is on `origin/main`'s head and the release worktree is removed

## Integration

**Called after** [OPTIONAL]: merging release-bound PRs to `main`
**Reference** [REQUIRED]: `RELEASING.md` — the authoritative process this skill automates; if they disagree, RELEASING.md wins and this skill needs a fix
