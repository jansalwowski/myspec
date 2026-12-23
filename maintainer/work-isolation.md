---
title: "Work Isolation Procedure"
purpose: "How to ask, record, and carry out the develop-vs-worktree decision once an isolation hook blocks"
updated: 2026-12-23
---

# Work Isolation Procedure (develop vs worktree)

`.claude/rules/work-isolation.md` is the always-loaded contract; this file is the procedure the isolation hooks' block messages point at. Read it when a block fires.

Where code gets written is the user's call, not the agent's, with one exception: a small change (see "At the start"). `require-isolation-decision.sh` (PreToolUse `Write|Edit`) blocks the first source edit in the main checkout until the answer is recorded; `guard-worktree-context.sh` (PreToolUse `Bash`) blocks branch mutations on the main checkout always, tree-specific commands there once a session has chosen a worktree, and a Bash write the Write tool would not be allowed to make.

Edits under `maintainer/`, `.claude/`, `docs/` and the root agent files do not trigger the **question** on a feature branch — doc work there is not gated on an isolation decision — unless `.myspec.json` sets `isolation.gateDocs: true`, which asks it for them too. On a protected HEAD they are asked like source, with no setting: a detached HEAD, the default branch, or a branch matching an `isolation.protectedBranches` glob (add the integration and release branches there, e.g. `["develop", "release/*"]`). A doc written there lands on the integration branch. They are *not* exempt from an answer already given: once a session is in worktree mode, a doc edit aimed at the main checkout is blocked like any other. Two paths are pinned to the main checkout whatever the answer: `.claude/state/` (live session logs, session-state files, the ID registry) and `maintainer/memory/sessions/` (the session archive); `isolation.gateDocs` never gates them. `.myspec/brainstorm/` (the visual companion's screens and session files) is never gated at all: no question on any branch, and a worktree answer does not block it. Neither is a gitignored file, such as the main checkout's `.env`: it never reaches a branch, and a worktree cannot replace it. A tracked file stays gated even when an ignore rule matches it, and so do a link (it writes through to its target) and a path under the worktree root.

A file written through `Bash` is judged as a `Write` of that file when the command names it, `bash -c` and `eval` payloads included: a redirect or heredoc (`>`, `>>`, `>|`), `tee`, `sed -i`, `perl -i`, `mv`, `cp`, `rsync`, `install`, `ln`, `rm`, `touch`, `truncate`, `dd of=`, `patch`. In worktree mode, `MYSPEC_ALLOW_MAIN_CHECKOUT=1` lifts this block as it does the command block below. A write the command does not name — an interpreter's (`python -c`, `node -e`), a variable path — is recorded by `mark-code-changed.sh` after it lands, never blocked. Edit files in the main checkout with `Write`/`Edit` or a named Bash target, never an interpreter one-liner.

## At the start

**A small change is not asked about.** When the whole request takes the "Small change" route of `.claude/rules/workflow.md`, record `develop` with the command the block message gives, and say so in one line before the edit, so the user can overrule it. Ask anyway when the user mentioned a branch or a worktree. `--prompt` ties that decision to the user's current request: the next one is blocked again and judged on its own. Within the request nothing blocks: a request that also holds larger work is asked about from the start. It is not an answer of the user's, so no skill treats the session as one that answered `develop`. The message leaves this exception out for a subagent, and where the installed `workflow.md` has no such route.

When the change outgrows the route, ask, and record the answer: it replaces that decision. After "Worktree", carry over what is already edited, then record the worktree's path: `promote-to-worktree.sh --branch <type>/<slug> --base <current branch> --title "<subject>" --no-pr --only <path>...` moves those files to a branch in a new worktree. After "develop", leave the edits uncommitted in the main checkout: the next stage builds on them there, and a commit on the base branch cannot be promoted later (see "develop mode").

For all other work, on the block, call `AskUserQuestion` with one question — `header: "Isolation"`, options `develop` and `Worktree` — then record it:

```
set-isolation.sh <session_id> develop|worktree
```

The block message prints the exact command with the path resolved: `set-isolation.sh`, like every helper named in this file, runs from the myspec plugin's `lib/` (`${CLAUDE_PLUGIN_ROOT}/lib/` inside a skill), never from `.claude/`, and the hook's messages are where the resolved path comes from. The session id is embedded in that message, and that is the only id you type (`--this-session`, below, types none). Never take one from `.claude/state/sessions/` filenames: every session in the checkout has a file there, and nothing shows which is yours. `set-isolation.sh` refuses to change a live decision already recorded under an id; if the user really changed the answer, `--reset` it first. Mark one option `(Recommended)` from the heuristic below; presenting them as equals wastes the prompt.

| Recommend `develop` | Recommend `Worktree` |
|---|---|
| Single-file fix, config tweak, copy change | Multi-file or cross-layer change |
| The user said they want to see it running now | Dependency bumps, lockfile churn |
| Debugging where the next step depends on live output | Anything touching the build, SSR, or framework config |
| Small test or fixture edit | Needs a full build or a long e2e run |
| | Risky refactor, or the user is likely to want it reverted wholesale |

Do not ask about a PR here. That question belongs at the end, when the size of the change is known.

**A skill that asks the question itself** records the answer with `set-isolation.sh --this-session develop|worktree`, before any subagent edits. The script reads the id from `CLAUDE_CODE_SESSION_ID`, which Claude Code gives the Bash tool and which equals the id the hooks get, so no id is typed. `/myspec:feature-implement` Step 0 does this when it implements in the main checkout and `git-state.sh` prints `isolation: none`. It adds `--this-branch`: the answer then covers the current branch only, `git-state.sh` prints `isolation: branch` (no "develop mode" answer, so this file's develop rules do not apply to it), and the hooks ask again once the main checkout is on another branch.

**Subagents cannot prompt.** Decide before dispatching. A subagent that hits the gate must stop and report back, not ask. A subagent shares its parent's session id, so it follows the parent's decision. No session inherits another session's answer: one without a decision is asked, and a subagent without one stops and reports. `isolation: "worktree"` subagents edit inside their worktree, which needs no decision, but an edit from a worktree back into the main checkout is gated like any other.

**Headless runs cannot prompt either.** A `claude -p` run has no one to ask, and its tool list rarely allows `set-isolation.sh`. The person answers when they start it: `MYSPEC_ISOLATION=develop claude -p ...`. The hooks read that value only while the session has no recorded decision. Set it on the command line of one run. Never export it from a shell profile or a CI job's environment: every session started from there, interactive ones included, would skip the question. For worktree mode, allow `Bash(<plugin lib>/set-isolation.sh:*)` in the run's tool list, so the session can record its worktree path.

## develop mode

Edits land in the user's checkout so they can test immediately. **Do not commit** unless asked: end-of-work promotion moves an uncommitted working-tree diff, and commits on the base branch cannot be promoted without rewriting the user's local branch — `promote-to-worktree.sh` refuses rather than doing that silently. One exception: when `/myspec:feature-implement` records `develop` because the user chose to implement on the current branch, it commits after each task on that branch, and `/myspec:feature-complete` opens the PR from it.

Branch mutations stay blocked in develop mode, with one exception. On a branch that is not protected, the session may bring in the branch's own upstream: `git pull` or `git pull --ff-only` (optionally naming that upstream's remote and branch), or `git merge` of `@{u}`, the upstream's name, or `origin/<current branch>` when the branch has no upstream (`--no-edit`, `--ff-only` and `-q` allowed). `git pull --rebase`, a pull the repository configures to rebase, a merge of any other ref, `checkout`, `switch` and `rebase` are still blocked. So is a pull or merge in a command that passes git options such as `-c`, or that also runs `git config`, `git remote`, `git branch` or `git tag`: run it as its own command. When a block names the `!` route, ask the user to run the command themselves.

## worktree mode

```
git worktree add -b <type>/<slug> "$(git rev-parse --show-toplevel)/.claude/worktrees/<slug>" origin/<default-branch>
worktree-provision.sh "$(git rev-parse --show-toplevel)/.claude/worktrees/<slug>" --base origin/<default-branch>
set-isolation.sh <session_id> worktree --worktree-path <abs worktree path>
```

The worktree block message prints both commands with their paths resolved, and the local default branch as the base when there is no `origin` remote (a skill reads them from `_shared/worktree-provisioning.md`).

Provisioning links each `isolation.provision.symlink` entry (default `node_modules`) except one pinned by a lockfile the branch changed or that differs from the main checkout's, which needs a real install instead, as does a worktree that will build or serve the app, since anything written into a linked directory lands in the main checkout (`--no-symlink`, then install); it copies the lint cache and keeps both out of git; `.myspec.json` `isolation.provision` extends the lists. Never symlink a build output directory. Recipe and rationale: `_shared/worktree-provisioning.md` in the plugin.

Absolute paths and `git -C <worktree>` for every git call. Write files with the Write tool. Provisioning records what it linked; the Stop hook blocks when a recorded lockfile changed since, or a recorded link moved, and says to rerun provision. Link dependency directories only through provision: a hand-made link is not compared, and doctor reports it.

`guard-worktree-context.sh` enforces the split for Bash: while this session is in worktree mode, builds (`build:<target>` scripts included), installs, e2e runs, `lint:fix`, `docker compose exec`, `git push` and `git worktree prune` are blocked in the main checkout (the list is the setting `isolation.blockInMain`: a project's patterns extend its default, and `isolation.ignoreBlockInMain` drops a default one). Everything else stays allowed by default: lint, dev servers, unit tests, read-only git (`git worktree prune --dry-run` included), and a push that only deletes remote branches (`git push origin --delete <branch>` or `git push origin :<branch>`). A project's own `isolation.blockInMain` entry blocks whatever it matches, these included. When the main checkout genuinely is the right place — refreshing the symlinked `node_modules`, say — prefix the command with `MYSPEC_ALLOW_MAIN_CHECKOUT=1`.

A PR is always opened when the work is done — the user cannot inspect a worktree in the IDE. In a repo without an `origin` remote no PR is offered: commit on the branch, and give the user its name and the worktree path.

## At the end (develop mode only)

Run `git remote get-url origin` first. When it fails, no PR is possible, because `promote-to-worktree.sh` pushes to `origin`: do not offer one, leave the changes uncommitted, and say so.

Otherwise ask whether to open a PR. If yes, run the plugin's `promote-to-worktree.sh` — `/myspec:feature-complete` does, and the isolation hook's block message prints its resolved path:

```
promote-to-worktree.sh --branch <type>/<slug> --title "<conventional commit subject>" \
  --only <path> [--only <path>]... [--body-file <path>] [--trailer "<Key: value>"]... [--session-url <url>]
```

It copies the diff into a fresh worktree, commits, provisions, pushes, and opens the PR against the default branch (`--base` overrides). The main checkout never changes branch and is restored once the push succeeds — the diff lives on the branch, and a copy left behind only arms a conflict at the next pull. **Always pass `--only`**: the main checkout is shared, and an unscoped promotion bundles concurrent agents' and the user's own WIP into one PR. `--keep-tree` keeps the diff for local testing; you then own clearing it before pulling.

## Resetting

```
set-isolation.sh --show                 # current decisions
set-isolation.sh --reset <session_id>   # force a re-ask
```

The isolation hook's ask message prints both with the path resolved.

A decision lasts as long as the session id, so a session resumed the next day keeps its answer. A worktree decision also outlives its worktree. Once `/myspec:feature-complete` removes the worktree, an edit in the main checkout is still blocked, and the block says to create the next worktree and record it with `set-isolation.sh <session_id> worktree --worktree-path <abs worktree path>`. Do not ask the user again. A memory or other doc written after the merge goes in that new worktree; `.claude/state/` and the session archive stay in the main checkout. To leave worktree mode, `--reset` the decision and ask.
