---
name: "fix-issue"
description: "Use when one triaged myspec issue (status:ready) should be fixed end to end: reproduce it, find the root cause, fix it test-first, review, and open or merge the PR. Repo-local maintainer skill (not shipped with the plugin). Keywords: fix issue #N, work the next issue, fix the ready issues one by one. Do NOT use to triage or label issues (triage), to review someone else's PR (review-pr), or for a release (release)."
---

# Fix issue

Fix one myspec issue at a time, from repro to merged PR. Repo-local maintainer skill: it lives in `.claude/skills/` and is not shipped in the plugin. myspec is an SDD framework used by many projects, so a fix must stay general, cheap to run and small.

**Announce at start:** "Fixing #N."

## Rules

- One issue per run. Finish it, report it, and ask before starting the next one.
- Do not trust the issue body. It is a lead, not a spec: in one 2026-12 run, 3 of 6 bodies named the wrong cause or asked for a fix that had already been reverted.
- Work in a worktree from `origin/main`, never in the shared checkout.
- Merge only when the maintainer said so for this run. Otherwise open the PR and stop.
- If the right outcome is no code change (the premise is wrong, or the fix was reverted on purpose), say so and ask before closing the issue.

## Workflow

### 1. Set up

```bash
git fetch origin
git worktree add -b fix/<N>-<slug> .claude/worktrees/fix-<N> origin/main
git -C .claude/worktrees/fix-<N> branch --unset-upstream
```

The branch must not track `origin/main`: the push guard blocks a push from a branch that does. Read the issue with its comments (`gh issue view N --json title,body,comments`). The triage comment often corrects the body.

### 2. Reproduce

Get a real repro before you read the suggested fix: pipe the payload into the hook, run the lib script, or build a fixture. Build fixtures under `$(cd "$TMPDIR" && pwd -P)`: on macOS `$TMPDIR` sits under a `/var` symlink, and hooks then judge every file to be outside the repo. Write down the command and its output.

### 3. Find the root cause and why the code is that way

1. Find the line that produces the wrong result.
2. Run `git log -S '<text>'` or `git log -G '<regex>'` on that line and read the commits that wrote it. Look for a commit that undid the change the issue asks for: then the issue reopens a settled decision, and the commit message says why.
3. State the root cause in one sentence, and say how far it reaches: every input form that takes the same path, not only the one in the issue.

### 4. Write the tests first

Add the failing tests to the suite next to the code (`hooks/tests/`, `lib/tests/`, `scripts/tests/`). Run them and see each new test fail. A test that passes before the fix tests nothing: two did in the 2026-12 run, one because the fixture file did not exist, one because the inputs did not reach the code path.

Where no test is possible (a skill or migration text that a model follows), run the text with `claude -p --model sonnet --allowedTools "Read,Edit,Write,Bash" -- "<prompt>"` on two fixtures: one where it must act and one where it must not. macOS has no `timeout` command.

### 5. Fix

Make the smallest change that removes the root cause. Reuse helpers from `lib/` before you write new ones.

### 6. Challenge the fix

Before review, answer each question with a run, not with reasoning:

| Question | When |
|---|---|
| What else now meets the new allow condition? List the inputs: symlinks, hard links, `..`, globs, tildes, quoting, a `cd` earlier in the command, `bash -c` payloads, paths that do not exist yet | Any change that lets more through a guard |
| Does the new test fail when the fix is turned off? Undo the key line, run the suite, restore it | Every fix |
| Does a rule of the thing that runs this forbid it? For example, `update` must not modify files outside the manifest without a listed exception | A migration, skill reference or blueprint |
| Does an old test now fail? Check it against real behaviour before you change it: an old test can hold a wrong premise | Every fix |

Run every suite the change touches, plus `scripts/tests/self-install.test.sh` when `framework-files/` changes (it compares this repo's installed copies). Run suites with `TZ=UTC`. The guard suite takes about 3 minutes, so run it in the background.

### 7. Commit, PR and review

```bash
git push origin HEAD:refs/heads/fix/<N>-<slug>
gh pr create --head fix/<N>-<slug> --title "<type>(<area>): <summary>" --body "Closes #N ..."
```

The PR body holds the root cause, the change, and the tests with their before and after results. `gh pr edit` fails with this repo's token. To change the body, use `gh api -X PATCH repos/<owner>/<repo>/pulls/<n> -F body=@<file>`.

Start one independent review agent. Give it the worktree path, the diff command, the intent, and what to check. Do not give it your conclusions. Ask it to prove each finding by running something. Fix what survives, in a new commit, then run the suites again.

### 8. Merge

Wait for CI with `gh pr checks <n> --watch` in the background. Right after a push it may report no checks yet. A failure in a file the PR does not touch usually means main moved: merge `origin/main` into the branch and push. A macOS job cancelled with no steps had no runner ("not acquired by Runner"). Rerun it, or report it if the suites it runs are not touched by the PR. Merge with `gh pr merge <n> --merge --match-head-commit <sha>`, check that the issue closed, then remove the worktree and the branch.

### 9. Report

Give the maintainer:

- the root cause and why the code was that way
- what review found and how it was fixed
- one insight that could change this skill, if there is one

Then ask whether to start the next issue.

## Verification Checklist

- [ ] The repro command and its output are recorded, from before the fix
- [ ] `git log -S` or `-G` was read for the lines the fix changes
- [ ] Every new test failed before the fix, and a mutation check failed with the fix turned off
- [ ] For a looser guard: each input form in the table in step 6 was tried
- [ ] Every touched suite passes with `TZ=UTC`, and self-install passes when `framework-files/` changed
- [ ] An independent review ran, and each finding that survived was fixed or answered in the PR
- [ ] CI is green, or the one cancelled job is explained; merged only on the maintainer's go
- [ ] The issue is closed and the worktree and branch are removed
