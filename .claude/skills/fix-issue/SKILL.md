---
name: "fix-issue"
description: "Use when one triaged myspec issue (status:ready) should be fixed end to end. Repo-local maintainer skill (not shipped with the plugin). Keywords: fix issue #N, fix the next ready issue, fix the ready issues one by one. Do NOT use to triage or label issues (triage), to review someone else's PR (review-pr), or for a release (release)."
---

# Fix issue

Fix one myspec issue at a time, from repro to merged PR. Repo-local maintainer skill: it lives in `.claude/skills/` and is not shipped in the plugin. myspec is an SDD framework used by many projects, so a fix must stay general, cheap to run and small.

**Announce at start:** "Fixing #N."

## Rules

- One issue per run. Finish it, report it, and ask before starting the next one.
- Do not trust the issue body. It is a lead, not a spec: in one 2026-12 run, 3 of 6 bodies named the wrong cause or asked for a fix that had already been reverted.
- Asking for this skill is the maintainer's isolation choice: worktree mode, PR at the end. Work in a worktree from `origin/main`, never in the shared checkout.
- An issue labeled `breaking` or in the next major's milestone must not land on `main` (RELEASING.md: the `/release` gate then refuses every minor and patch). Stop and ask whether to target the major's integration branch or hold the PR unmerged.
- Merge without a separate go once the review is done, its surviving findings are fixed and CI is green on that head (maintainer decision, 2026-12-29). A maintainer who asks for the PR only gets step 7 and no merge.
- If the right outcome is no code change (the premise is wrong, or the fix was reverted on purpose), say so and ask before closing the issue.

## Workflow

### 1. Set up

No N given: take the highest-priority `status:ready` issue that no open PR closes, and confirm it with the maintainer before you go on.

Read the issue with its comments (`gh issue view N --json title,body,comments,labels,milestone`). The triage comment often corrects the body. Check the `breaking` rule above. If the files the fix will touch overlap an open PR's files (`gh pr list --state open --json number,headRefName,files`), branch from that PR's branch instead of `origin/main` and say so in the PR, or ask: two branches from `main` that edit the same files collide.

```bash
git fetch origin
wt="$(git rev-parse --show-toplevel)/.claude/worktrees/fix-<N>"
git worktree add -b fix/<N>-<slug> "$wt" origin/main
git -C "$wt" branch --unset-upstream
"$(git rev-parse --show-toplevel)/lib/worktree-provision.sh" "$wt" --base origin/main
```

Shell variables do not survive between Bash calls: write the worktree path literally from here on. The branch must not track `origin/main`: the push guard blocks a push from a branch that does. If an isolation hook's block message gives your session id, record the choice with `lib/set-isolation.sh <session_id> worktree --worktree-path "$wt"` (maintainer/work-isolation.md).

### 2. Reproduce

Get a real repro before you read the suggested fix: pipe the payload into the hook, run the lib script, or build a fixture. Build fixtures under `$(cd "${TMPDIR:-/tmp}" && pwd -P)`. An unset `TMPDIR` would make `cd ""` a no-op and put the fixtures in the checkout. On macOS `$TMPDIR` sits under a `/var` symlink, and hooks then judge every file to be outside the repo. Write down the command and its output.

For a failing eval case, follow the eval list in step 4 before you decide that there is no repro.

No repro on `origin/main`: check whether a merged PR fixed it (`git log -S`). Then report it and ask before closing the issue. Do not write a fix.

### 3. Find the root cause and why the code is that way

1. Find the line that produces the wrong result.
2. Run `git log -S '<text>'` or `git log -G '<regex>'` on that line and read the commits that wrote it. Look for a commit that undid the change the issue asks for: then the issue reopens a settled decision, and the commit message says why.
3. State the root cause in one sentence, and say how far it reaches: every input form that takes the same path, not only the one in the issue.

### 4. Write the tests first

Add the failing tests to the suite next to the code (`hooks/tests/`, `lib/tests/`, `scripts/tests/`). Run them and see each new test fail. A test that passes before the fix tests nothing: two did in the 2026-12 run, one because the fixture file did not exist, one because the inputs did not reach the code path.

Where no test is possible (a skill or migration text that a model follows), run the text with `claude -p --model sonnet --allowedTools "Read,Edit,Write,Bash" -- "<prompt>"` on two fixtures: one where it must act and one where it must not.

When an eval case fails, read the failing run's trace before you blame the skill or the grader. `scripts/evals/run.sh` keeps the trace of each run that did not pass and lists it under "Kept traces"; `MYSPEC_EVAL_KEEP_TRACES=all` keeps the passing runs' too. In #591 the first failures came from the case prompt, which stopped the run one step before the graded step. The trace showed that, and only then did the skill's real gap show.

For an issue about a failing eval case:

1. **Reproduce it on the model that failed:** `MYSPEC_EVAL_KEEP_TRACES=all scripts/evals/run.sh --mode full --runs 8 --case <case> --models <model>` on `origin/main`.
2. **Read the trace of every failed run**, not only the first, and name the cause of each (`eval-trace-fix` steps 3 and 4). In #929 the triage comment named one trigger, and it explained 2 of the 4 failures.
3. **If `main` passes:** the prompt may be too easy. When a failed trace shows the reported defect, write one sharper prompt from it and run that on `main`. In #928 the old prompt passed 15 of 15 with and without the fix, and the sharper one 0 of 8 on `main`. If `main` passes that too, but the trace shows the defect and the faulty text is still on `main`, the defect is intermittent: report the pass rates and ask the maintainer. Without such a trace, there is no repro: follow "No repro" in workflow step 2.
4. **Prove the fix by its cause.** Skill text: commit the change and any new prompt, then run `scripts/evals/run.sh --mode screen --models <model> --case <case>`, and its 15-run A/B when the verdict is `inconclusive` (P007). A `regex` grader on the reply: use the replay below instead. Any other cause: run the command from item 1 on `origin/main` and on the branch, with `--runs 15` on each side. The screen cannot prove those: it copies HEAD's `evals/` to both sides, and it selects no case for a change in `hooks/`, `lib/`, `framework-files/` or `scaffolding/`.

For a wrong `regex` grader on the reply (no `target:` in its frontmatter), item 4 is a replay, because the same reply always gets the same verdict. A reply that the pattern on `origin/main` misjudges is the repro, even when every run passes (item 3 does not apply). It may be a sentence written for the issue, when the skill's rule clearly says whether it is correct:

1. Collect real replies before you write the pattern: the item 1 command on every case that has the grader. The reply is the last assistant text in each kept trace. Read them all, and label each one correct or wrong by the skill's rule, not by the grader's verdict.
2. Add the misjudged replies, and any wrong ones you collected, to `grader-samples.json` as `pass` or `fail` samples, and see each misjudged one fail the check before you change the pattern. Write a reply by hand only when no run gave one, and say in the PR which samples are not recorded replies.
3. After every pattern change, run `node scripts/evals/check-graders.mjs` and test the pattern on all collected replies, with a Node `RegExp` and the grader's `flags` (`grep` gives other verdicts). Every correct reply must pass and every wrong one must fail. In #1014 the 32 replies showed that a correct one often offers to save later, and a rule against asking again must let that pass.
4. Run each case once with the final pattern, to prove that the harness reads it the same way.

A later edit makes results out of date. After a skill edit, run the branch side again. After a prompt edit in a skill fix, run both sides again.

### 5. Fix

Make the smallest change that removes the root cause. Reuse helpers from `lib/` before you write new ones.

### 6. Challenge the fix

Before review, answer each question with a run, not with reasoning:

| Question | When |
|---|---|
| What else now meets the new allow condition? List the inputs: symlinks, hard links, `..`, globs, tildes, quoting, a `cd` earlier in the command, `bash -c` payloads, paths that do not exist yet | Any change that lets more through a guard |
| Which verdicts changed? Generate several hundred commands, run the old hook and the new one on each, from the main checkout and from a linked worktree, and read every change. Generate each input form from the row above, and assignments in front of a command. Run each newly allowed command for real in a scratch repo, in bash and zsh, and see where it acts | Any change to what a guard blocks or allows, also one meant only to block more: in #1018 such a change allowed a form that was blocked before |
| Does the new test fail when the fix is turned off? Undo the key line, run the suite, restore it | Every fix |
| Does a rule of the thing that runs this forbid it? For example, `update` must not modify files outside the manifest without a listed exception | A migration, skill reference or blueprint |
| Does an old test now fail? Check it against real behaviour before you change it: an old test can hold a wrong premise | Every fix |

Run every suite that reads a changed file, not only the one next to it: `grep -rl '<file name without .sh>' hooks/tests lib/tests scripts/tests` lists the suites that name it. For a file in `lib/`, also run the suites of the scripts that source it (`grep -rl --exclude-dir=tests '<file name>' hooks lib scripts`, and again for each lib file in that list): the guard suite never names `lib/command-scan.sh`, but it tests it. Add `scripts/tests/self-install.test.sh` when `framework-files/` changes (it compares this repo's installed copies), and `scripts/tests/eval-project-instructions.test.sh` when `evals/`, `framework-files/` or `scaffolding/` changes (CI runs it on those paths). Run suites with `TZ=UTC`. The guard suite takes about 2 minutes, so run it in the background.

For a changed shell file, check the syntax on stock bash 3.2, which CI uses: `docker run --rm -i bash:3.2 bash -n < <file>`. The bash 3.2 of macOS accepts code that stock 3.2 rejects, such as an unquoted `esac` in a case pattern list. Remove the image afterwards if you pulled it.

### 7. Commit, PR and review

```bash
git -C <worktree> push origin HEAD:refs/heads/fix/<N>-<slug>
gh pr create --base <main, or the PR branch from step 1> --head fix/<N>-<slug> --title "<type>(<area>): <summary>" --body "Closes #N ..."
```

The PR body holds the root cause, the change, and the tests with their before and after results. `gh pr edit` fails with this repo's token. To change the body, use `gh api -X PATCH repos/<owner>/<repo>/pulls/<n> -F body=@<file>`.

Start one independent review agent. Give it the worktree path, the diff command, the intent, and what to check. Do not give it your conclusions. Ask it to prove each finding by running something, and to return at most 10 findings, worst first, each as `file:line`, severity, claim, and the command with its output. Fix what survives, in a new commit, then run the suites again.

### 8. Merge

Wait for CI with `gh pr checks <n> --watch > <log> 2>&1` in the background. Do not pipe it into `tail`: the exit code is then the one of `tail`, and a failed run looks green. Right after a push it may report no checks yet. A failure in a file the PR does not touch usually means main moved: merge `origin/main` into the branch and push. A macOS job cancelled with no steps had no runner ("not acquired by Runner"). Rerun it, or report it if the suites it runs are not touched by the PR.

The merge deletes the PR's branch on GitHub, which can close a PR based on it. List those first with `gh pr list --state open --base fix/<N>-<slug> --json number,title` and retarget each one (`maintainer/conventions.md`, "Stacked PRs"). A PR that itself sits on another PR waits until that parent is merged and its base is `main`. Merge with `gh pr merge <n> --merge --match-head-commit "$(git -C <worktree> rev-parse HEAD)"` (a short SHA fails), check that the issue closed, then remove the worktree and the branch.

### 9. Report

Give the maintainer:

- the root cause and why the code was that way
- what review found and how it was fixed
- one insight that could change this skill, if there is one

Then ask whether to start the next issue.

## Verification Checklist

- [ ] The `breaking` label and milestone were checked before branching
- [ ] The repro command and its output are recorded, from before the fix
- [ ] For an eval case: the failure was reproduced on the model that failed, every failed trace was read, and the results in the PR are from the final text
- [ ] For a `regex` grader on the reply, instead of the line above: the misjudged reply is recorded, all collected replies were read and labeled, and the final pattern was replayed on all of them
- [ ] `git log -S` or `-G` was read for the lines the fix changes
- [ ] Every new test failed before the fix, and a mutation check failed with the fix turned off
- [ ] For a looser guard: each input form in the table in step 6 was tried
- [ ] For any change to a guard's verdicts: old and new were compared on generated commands, and every changed verdict was read
- [ ] Every suite that reads a changed file passes with `TZ=UTC`, with self-install and eval-project-instructions where their paths changed
- [ ] An independent review ran, and each finding that survived was fixed or answered in the PR
- [ ] CI is green, or the one cancelled job is explained; merged only after the review findings were fixed
- [ ] The issue is closed and the worktree and branch are removed
