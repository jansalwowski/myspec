---
name: "feature-complete"
description: "Use when implementation is done and every plan task is checked off or deferred. Keywords: finish feature, archive plan, merge branch, finish PR. Do NOT use mid-implementation."
tags: [feature, documentation, completion, workflow, branch, merge, pr]
---

# Feature Complete

## Prerequisites
- `${aiDir}/features/{feature}/implementation-plan.md` exists — it is what step 7 archives and what records progress. Without one, stop: "no implementation-plan.md for {feature} — run /myspec:feature-plan and /myspec:feature-implement first; a feature already completed has its plans under `plans/`."
- Implementation is complete (all planned tasks done)

## Workflow

### Phase 1 — Docs Sync

1. **Read Current State**
   - Read `${aiDir}/features/{feature}/tech-spec.md`
   - Read `${aiDir}/features/{feature}/spec.md`
   - Read `${aiDir}/features/index.yaml` entry for this feature

2. **Validate Implementation Steps**
   Reconcile the numbered outline with what shipped. The archived plan, not the tech-spec, records progress:
   - If done differently, rewrite the step to match reality
   - If skipped or deferred, say so in the step with the reason

3. **Update File Inventory**
   Compare planned vs. actual:
   - Add files that were created but not planned
   - Remove files that were planned but not created
   - Update "Action" column to reflect what actually happened
   - Update "Purpose" if it changed

4. **Document Decisions Made**
   For any decisions made during implementation:
   - Add to Decisions section with ADR format
   - If decision contradicts original plan, update relevant sections

5. **Update Frontmatter**
   - Update `last_updated` to today's date
   - If spec changed, verify `based_on_spec_version` matches

6. **Update Feature Manifest**
   In `${aiDir}/features/index.yaml` (or `${aiDir}/features/{feature}/index.yaml` for sub-features):
   - Update `status` (in-progress → complete)
   - Replace `note:`, never append to it: delete it when nothing is deferred, else reduce it to a one-line deferral pointer (≤150 chars, e.g. `"CSV export deferred; see plans/2026-04-30-reports.md"`). History goes to `CHANGELOG.md` (step 7); PR state and SHAs go nowhere — they go stale on merge
   - Update `phase` if documentation phase changed

   **Note**: If this is a sub-feature, update the feature-level `${aiDir}/features/{parent}/index.yaml` instead of the main index.yaml.

7. **Archive Implementation Plan**
   - Read the plan's `title` frontmatter → convert to kebab-case for the archive filename
   - Create `plans/` directory if it doesn't exist
   - Move `implementation-plan.md` → `plans/{YYYY-MM-DD}-{kebab-title}.md` (use today's date)
   - Add `archived: {date}` field to the archived plan's frontmatter
   - If filename collision (same date + name already exists), append `-2`, `-3` suffix
   - If `CHANGELOG.md` doesn't exist, create it:
     ```markdown
     ---
     title: {Feature Name} Changelog
     type: changelog
     created: {date}
     ---

     # {Feature Name} Changelog

     | Date | Plan | Summary | Status |
     |------|------|---------|--------|
     ```
   - Insert a new row as the first data row of the table in `CHANGELOG.md`, under the `|------|` line (never above the frontmatter):
     `| {date} | [{plan title}](plans/{filename}.md) | {one-sentence summary of what this plan implemented} | {complete|partial} |`
   - Use `partial` status if any plan tasks were deferred or skipped
   - The summary names what a user or caller can now do, not the work done:
     - ✗ `Implemented tasks 1-12 and fixed review findings.`
     - ✓ `Admins can export monthly reports as CSV; PDF export deferred.`

8. **Cross-Reference Check**
   - If dependencies changed, update `dependencies.md` bidirectionally
   - If a feature now uses this one, you (the agent) add it under this feature's `## Dependent Features` with what it uses (an interface from tech-spec.md Key Interfaces), and add this feature under `## Feature Dependencies` in `${aiDir}/features/{consumer}/dependencies.md` (headings: [`_shared/spec-template.md`](../_shared/spec-template.md#dependenciesmd)). Do not edit the consumer's spec.md or tech-spec.md: tell the user to run `/myspec:feature-update {consumer}` if its spec needs to change

9. **Topology Check** — only if this feature added a workspace member, a top-level
   command, or a new shared package. The topology file is where `feature-tech-spec`
   looks for reuse candidates, so a package that never lands there is invisible to
   every later feature and gets reimplemented.
   - `node "${CLAUDE_PLUGIN_ROOT}/lib/backbone-audit/audit.mjs"` — no `--severity`
     filter here: the finding for an undocumented command is `low`, so filtering
     would hide one of the three cases this step exists for
   - Exit 3: the project has no topology file, or the audit refused to run — skip,
     and say which in the completion summary
   - Exit 1 or 2: add the new units, or run `/myspec:backbone-sync`
   - Exit 0: low and medium findings do not change the exit code, so read the
     MISSING and STALE blocks and add any new unit listed there. If a NOT CHECKED
     block has entries, the sweep that would have found a new unit did not run:
     also compare the new units against the file by hand

10. **Compact tech-spec.md** — the tech-spec describes the feature as it now stands; history lives in `CHANGELOG.md` and `plans/`. Skipping this lets every iteration stack another layer until the doc contradicts the code.
    - Remove checkbox task lists (`- [ ]` / `- [x]`) anywhere in the file; a checkbox Implementation Steps list becomes the numbered outline from the `feature-tech-spec` template
    - Delete superseded blocks: decisions, steps, or passages marked superseded or replaced, or contradicted by a later decision. Keep the one in force
    - Delete status banners the code has outrun (e.g. "not wired up yet" for a routed page)
    - File Inventory lists only files that exist: drop rows for deleted files, including create-then-delete pairs
    - Keep Architecture, Key Interfaces, contracts, decisions in force, Edge Cases
    - If anything was removed, end the summary of the CHANGELOG row from step 7 with `Compacted tech-spec.md.`

**Phase 1 checklist:**

- [ ] Implementation Steps outline matches what shipped
- [ ] tech-spec.md compacted: no checkbox task lists, superseded blocks, or rows for deleted files (step 10)
- [ ] File Inventory updated to match actual created/modified files
- [ ] `status` in `${aiDir}/features/index.yaml` updated to `complete`
- [ ] `last_updated` in tech-spec.md frontmatter updated to today
- [ ] Implementation plan archived to `plans/` directory
- [ ] `CHANGELOG.md` updated with new entry
- [ ] Topology file updated if the feature added an app, package, or command (step 9)

### Phase 2 — Verification

1. Remove any leftover feature-implement orchestration marker (`"${CLAUDE_PLUGIN_ROOT}/lib/session-event.sh" implement stop`) — while it is set the Stop hook only warns on failing checks. Then run `"${CLAUDE_PLUGIN_ROOT}/lib/verify-suite.sh"`, in the foreground with a Bash `timeout` above its run time (at most 600000 ms; the default is 2 minutes), or with `run_in_background` when it can exceed 9 minutes, and wait for its result inside the turn (a Monitor or an until-loop on the task): never end the turn while it runs, because the next steps need its result. It runs each required `.claude/verification.json` check, except one that passed in an earlier run on this tree, or on one that differs only under `${aiDir}/` (Phase 1's doc edits), unless its `paths` match a changed file. A check with `paths` is reused across any change those paths do not match. It runs a check's `cleanup` itself after a timeout or an interrupt: a kill stops only the local client, and work it started in a container or on another host keeps running
2. Run project documentation audit command if configured
3. If all pass → continue to Phase 2b

**If failures detected:**
- Analyze failures against files changed in this feature branch
- **Failures are related to this feature → hard stop.** You (the agent) fix the cause in the feature's code or docs, then rerun only the failed checks with a fresh `MYSPEC_CHECK_RUN_ID`. When the fix needs a decision the spec does not settle, or the same check still fails after two fix attempts, stop and show the user the failing output instead of continuing to Phase 2b
- Failures appear unrelated (pre-existing or from parallel changes) → ask user to confirm, then continue to Phase 2b

### Phase 2b — Comprehension (optional)

The user has mostly seen this code as summaries. Offer one pass that has them explain why it is shaped this way. Under autopilot ([`_shared/autopilot.md`](../_shared/autopilot.md)), skip the offer and print `Autopilot: Comprehension → Skip — the pass needs the user's own answers`. With `--pr` in the arguments, skip it too and say so.

Ask once with `AskUserQuestion`: "Walk through the change and answer a few questions before merging?", options "Walk me through it" and "Skip", neither `(Recommended)`. On "Skip", go to Phase 3.

1. **Walkthrough.** `<base-branch>` is the branch Phase 3 integrates into: the default branch (the `default:` line of `"${CLAUDE_PLUGIN_ROOT}/lib/git-state.sh"`, [`_shared/git-helpers.md`](../_shared/git-helpers.md)) unless this branch was cut from another. Run `git merge-base HEAD <base-branch>`; if it exits non-zero, say so and skip the code paths, since a diff without a base silently drops every commit. Scope to the code files in tech-spec.md's File Inventory, never the `${aiDir}/` docs: `git diff <merge-base> -- <files>` covers commits and uncommitted edits; read any inventory file that is still untracked whole; and add the files the branch deleted (`git diff --diff-filter=D --name-only <merge-base>`), whose rows step 10 dropped from the inventory. Trace the main code paths: where each starts, the layers it crosses, where it writes state, each with file:line. Then list the tech-spec Decisions added in Phase 1 step 4, and every `Ruling:`, `Decision`, `Parked`, `Waiver` and `Deferred minor` entry from the Execution Log of the plan archived in Phase 1 step 7, with its cost-if-wrong or reason. If the plan has no Execution Log, say so and cover code paths only.
2. **Questions.** Ask three to five in one plain message (answers are in the user's words, so not `AskUserQuestion`). Pick the riskiest points from the walkthrough: what a ruling costs if wrong, where a transaction or ordering boundary sits and what breaks across it, why a default was chosen. Never quiz on names:
   - ✗ `What is the service that sends the invoice email called?`
   - ✓ `The retry runs outside the payment transaction. What happens if the email send fails after the charge commits?`
3. **Feedback.** For each answer: right → confirm in one line. Otherwise → the correct answer in a sentence with its file:line. No score, no retries.

Continue to Phase 3 whatever the answers.

### Phase 3 — Branch Integration

1. **Detect worktree** — run:

   ```bash
   gd=$(git rev-parse --path-format=absolute --git-dir) &&
     common=$(git rev-parse --path-format=absolute --git-common-dir) &&
     { [ "$gd" = "$common" ] || git rev-parse --show-toplevel; }
   ```

   Exit 0 with a path: the current checkout is a linked worktree. Exit 0 with empty output: it is the main checkout, never a worktree here. Non-zero exit: detection failed; stop and report the error instead of guessing.

   If it printed a path, record that **absolute path and the branch name now**. Step 4 removes the worktree after you may have `cd`'d elsewhere, and from outside the worktree this command no longer describes it, so step 4 must use the recorded values.

   If this session entered that worktree with the `EnterWorktree` tool, call `ExitWorktree` with `action: "keep"` before the first command outside it (options 1 and 4): Claude Code refuses a git command that runs in another checkout while the session is in an entered worktree. Never pick `remove` there: step 4 removes the worktree after its checks.

2. **Present options.** `--pr` in the arguments is the user's approval for option 2 only (never add it yourself): say so and take it without asking. Ask as usual on the default branch or a detached HEAD, without `origin`, or when the work is an uncommitted develop-mode diff. When `git remote get-url origin` fails, no PR is possible: say so, leave out option 2 but keep the other numbers, and offer option 5 as "Promote develop-mode work to a local branch".
   ```
   Implementation complete. What would you like to do?

   1. Merge back to <base-branch> locally
   2. Push and create a Pull Request
   3. Keep the branch as-is (I'll handle it later)
   4. Discard this work
   5. Promote develop-mode work to a branch and PR (the diff is uncommitted in the main checkout)

   Which option?
   ```

3. **Execute choice:**

   Options 1 and 2 carry only commits. Before either one, commit the feature branch's uncommitted feature docs: the Phase 1 edits, the manifest, and a `conformance-report.md` left uncommitted. For example, `git add ${aiDir}/features/{feature}/ ${aiDir}/features/index.yaml && git commit -m "docs({feature}): complete"`. Otherwise they stay behind, and the report's verdict history never reaches `delivery-metrics`. Option 5 promotes the uncommitted diff instead, so include `${aiDir}/features/{feature}/` in its `--only` paths.

   **Option 1 — Merge locally:**

   The `guard-worktree-context.sh` hook (if installed) blocks checkout, merge and pull on the main checkout; the `-c myspec.allowBranchOps=1` option, written right after `git`, marks this as a user-confirmed integration flow and is required for those commands to pass. The command still starts with `git`, so a `Bash(git:*)` permission rule allows it. `git branch -d` needs no prefix: the hook allows deleting a branch that no worktree has checked out, and blocks it (as git does) while one still does.

   Skip `git pull` when `<base-branch>` has no upstream. Git refuses to check out a branch that another worktree has, so first find where `<base-branch>` is checked out:

   ```bash
   git for-each-ref --format='%(worktreepath)' refs/heads/<base-branch>
   ```

   It printed a path: merge there, with the literal path as `<base-path>` (the hook refuses a variable). That tree may be another session's: if `git -C <base-path> status --porcelain` prints anything, stop and show the user the list before the pull and merge. The feature branch stays checked out in its worktree, so delete it only after step 4 has removed that worktree:

   ```bash
   git -c myspec.allowBranchOps=1 -C <base-path> pull
   git -c myspec.allowBranchOps=1 -C <base-path> merge <feature-branch>
   # Run verification again on the merged result, in <base-path>. In worktree mode,
   # when <base-path> is the main checkout, run unit tests and lint as they are; only a command
   # the guard blocks there (a build, an e2e run) gets the MYSPEC_ALLOW_MAIN_CHECKOUT=1 prefix,
   # after the block, because a prefixed command no longer matches a Bash(<command>:*) rule
   # After step 4:
   git -C <base-path> branch -d <feature-branch>
   ```

   If step 1 printed nothing, the main checkout has `<feature-branch>` checked out, step 4 does not run, and git refuses the delete: keep the branch and tell the user it is merged and can be deleted once the main checkout leaves it.

   It printed nothing: no worktree has `<base-branch>` checked out, so check it out here:

   ```bash
   git -c myspec.allowBranchOps=1 checkout <base-branch>
   git -c myspec.allowBranchOps=1 pull
   git -c myspec.allowBranchOps=1 merge <feature-branch>
   # Run verification again on merged result
   git branch -d <feature-branch>
   ```

   **Option 2 — Push and create PR:** when the branch carries `chore: set up myspec` from a develop-mode promotion, also tell the user to delete the setup copies left in the main checkout once it is merged, before pulling ([Develop mode](../_shared/git-helpers.md#develop-mode)).
   ```bash
   git push -u origin <feature-branch>
   gh pr create --title "<title>" --body "$(cat <<'EOF'
   ## Summary
   <2-3 bullets of what changed>

   ## Test Plan
   - [ ] <verification steps>
   EOF
   )"
   ```

   **Option 3 — Keep as-is:** Report branch name and stop.

   **Option 4 — Discard:**
   Confirm first:
   ```
   This will permanently delete:
   - Branch <name>
   - All commits: <commit-list>

   Type 'discard' to confirm.
   ```
   Wait for exact `discard` input. In a linked worktree (step 1 printed a path), skip the checkout: step 4 removes the worktree, then run `git -C <main-checkout> branch -D <feature-branch>`, where `<main-checkout>` is the first `worktree` line of `git worktree list --porcelain`. In the main checkout, when Option 1's lookup prints a path, git refuses the checkout below and so the delete: keep the branch and tell the user why. Otherwise (checkout prefix required — see Option 1):
   ```bash
   git -c myspec.allowBranchOps=1 checkout <base-branch>
   git branch -D <feature-branch>
   ```

   **Option 5 — Promote develop-mode work:** the session answered `develop` (procedure: `${aiDir}/work-isolation.md`; `git-state.sh` prints `isolation: develop`, not `branch`), so the work is an uncommitted diff in the main checkout and no feature branch exists yet. Offer it only then: when `/myspec:feature-implement` Step 0 already moved the feature to `feat/<name>`, the session is on that branch and options 1 to 4 apply. Scope it to the files this feature touched; the script never changes the main checkout's branch:
   ```bash
   "${CLAUDE_PLUGIN_ROOT}/lib/promote-to-worktree.sh" --branch feat/<name> --title "<conventional commit subject>" \
     --only <path> [--only <path>]... --body-file <pr-body> --session-url <url>
   ```
   It copies the diff into a fresh worktree, commits, provisions, pushes, opens the PR against the default branch, and restores the main checkout. Without an `origin` remote, add `--no-pr`: the branch stays local. It refuses when the local default branch is ahead of origin: resolve that with the user, never by resetting silently.

4. **Worktree cleanup** (only for options 1 & 4, and only if worktree was detected):

   Run from outside the worktree, using the path recorded in step 1 — never a re-derived one:

   ```bash
   "${CLAUDE_PLUGIN_ROOT}/lib/worktree-before-remove.sh" <recorded-worktree-path>
   git worktree remove <recorded-worktree-path>
   ```

   The first line runs the project's `isolation.beforeRemove` commands, such as stopping the worktree's dev stack; with none set it does nothing. Show the user any failure it reports; it never blocks the removal.

   **If removal is refused** (`contains modified or untracked files`): those files exist nowhere else. Never escalate to `--force` or `rm -rf` on your own. Show the user what is at stake:

   ```bash
   git -C <recorded-worktree-path> status --porcelain -uall
   ```

   Name the listed files and offer: commit them to the branch, move them into the main checkout, or delete them (unrecoverable). Carry out the choice, then remove the worktree.

   Once the worktree is gone, run the branch delete that Option 1 or Option 4 deferred to this step.

## Verification Checklist

- [ ] Phase 1 checklist fully satisfied (docs, manifest `complete`, plan archived, CHANGELOG row, tech-spec compacted)
- [ ] All required checks from `.claude/verification.json` passed — or failures confirmed unrelated by the user
- [ ] Comprehension pass offered once before Phase 3 (skipped under autopilot), and the merge never waited on its answers
- [ ] Branch resolved per the user's Phase 3 choice, or `--pr` from the user (merged / PR created / kept / discarded after typed confirmation)
- [ ] Worktree removed when options 1 or 4 were chosen and one existed — via the path recorded before any checkout
- [ ] No `git worktree remove --force` and no `rm -rf`: a refused removal was surfaced with its file list and resolved by user choice
- [ ] No checkout or merge ran without `-c myspec.allowBranchOps=1` when the guard hook is installed

## Integration

**Called by** [OPTIONAL — also runs standalone]: `/myspec:feature-implement` (after implementation is complete)
