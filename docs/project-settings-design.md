# Project settings for hooks and provisioning: design

Status: reviewed 2026-10-01; the review answers are folded in (see Decisions). Tracking: #212 (tracker), #230, #231, #232, #233, #221, #222, #193; #226 is decided here too.

## Problem

Framework hooks hardcode choices that projects legitimately need to make differently: what counts as a code edit, which checks a change should trigger, where a check's work actually runs, and how a fresh worktree gets its dependencies. A project's only lever today is pinning the hook file. A pin freezes the file out of every later fix, so the project trades one false result for all future ones. #210, #211 and #219 all describe a project that pinned or patched a hook locally and then fell behind.

The goal is that **the framework owns the scripts and the project owns the data.** A project should never need to edit or pin a hook to make it correct for its repository.

## Contexts the design must hold in

myspec is adopted by different organisations in different shapes. Every setting below is checked against all of these.

| Context | What it means for settings |
|---|---|
| Single-stack repo | Defaults must already be right; no setting should be required. |
| Monorepo, one ecosystem (npm/Yarn/pnpm/Bun workspaces, Cargo workspace, Go workspace, Gradle multi-project) | Per-package dependency trees, workspace links that resolve into the main checkout (#229), checks that only matter for some packages. |
| Polyglot monorepo (e.g. a PHP API, a TypeScript front end and a Go worker in one repo) | Several install steps in different directories, several toolchains, checks scoped by directory. No setting may assume one language. |
| Polyrepo (a set of repos, each with its own myspec setup, possibly on different framework versions) | Settings live per repo. Nothing may assume a sibling repo exists or shares its configuration. A write into another repo never arms this repo's gate (stop-gate R2). |
| Containerised development (Docker Compose, devcontainers) | Checks run inside a container that mounts the main checkout, not the worktree (#219). The mount layout differs per project. |
| Mixed teams | One developer runs checks in a container and another runs them natively. Today the mount layout is fixed in the committed compose file, so it is team policy; one-off differences go through `MYSPEC_*` env. A per-machine layer is deferred until an issue needs it (see Layers). |
| Restricted environments (offline, slow network, locked-down CI) | An install step must be optional and must say what it would have done. A setting cannot assume network access. |

## Principles

1. **Settings are data: commands, globs and paths, never stack names.** The framework never branches on "is this a PHP project". A project writes the command it runs and the paths it cares about. Defaults that cover common stacks stay data in the scripts (`DEP_DIRS`, `CODE_EXT`), as maintainer/conventions.md "Stack-agnostic content" requires.
2. **Absent means today's behaviour.** Every setting is optional, and with no settings every hook behaves exactly as it does on `main`. Nothing here is breaking; there are no renames.
3. **Extend before you replace.** A list setting adds to the framework default (`extra…`) or removes named entries from it (`ignore…`). It does not replace the default wholesale, because a replaced list silently misses every entry the framework adds later, which is the pinning problem again.
4. **One reader, one precedence.** Every hook and lib script reads settings through one helper with one precedence order (see Layers). No script parses `.myspec.json` its own way.
5. **Fail closed, say so.** A setting that cannot be read (bad JSON, wrong type) is ignored in favour of the default, and the hook names the ignored key in its message. A malformed setting never disables a gate silently. A setting that loosens a gate (skips a check, ignores a path) is listed by doctor so it can't become invisible policy.
6. **Repo-relative everywhere.** Every path and glob is relative to the repository root, and resolves the same in the main checkout and in a linked worktree. No setting holds an absolute path; `no-absolute-paths` and `paths.md` already require that of committed files.
7. **The schema is data too.** One schema file lists every key, its type, its default and the issue that introduced it. Doctor validates against it (#233), and the documentation table below is checked against it in `lib/tests`. A key added to a script without a schema entry fails a test.

## Layers

| Layer | File | Committed | Holds | Example |
|---|---|---|---|---|
| 1. Framework default | the scripts | yes (framework) | Common-stack defaults | `DEP_DIRS`, `CODE_EXT` |
| 2. Project | `.myspec.json`, `.claude/verification.json` | yes | Team policy | which checks exist, which paths trigger them, how a worktree installs |
| 3. Session | `MYSPEC_*` environment variables | no | One-off overrides | `MYSPEC_ALLOW_LINKED_MODULES=1` |

A later layer wins key by key. Objects merge; lists merge by the rule in principle 3. The existing `MYSPEC_*` variables keep working unchanged and are listed in the schema as the session layer.

**Deferred: a per-machine layer** (a gitignored `.myspec.local.json` between project and session). No issue has shown a setting that differs per machine: #221's mount (`./:/var/www/html`) is fixed in the committed compose file, so it is team policy. The reader takes its layers as an ordered list, so a machine layer can slot in between 2 and 3 later without changing any caller.

`verification.json` stays where the checks are. Settings about checks live on the check, so a check and its scope never sit in two files.

## Schema version

`lib/myspec-config.schema.json` carries a `version`, and that number is the versioned contract of `.myspec.json`. A key rename or removal bumps it and ships a one-shot migration in `framework-files/manifest.json` (run by `update`, recorded in `.myspec.json` `migrations`), so a project is never left holding a key nothing reads. An added key does not bump it: absent means today's behaviour (principle 2), so a project on the previous version reads the same under the new schema.

| Version | Since | Removed (with its migration) | Added |
|---|---|---|---|
| 1 | 2.11.0 | — | the keys the catalogue below listed at 2.11 |
| 2 | 3.0.0 | `project.description` (`3.0.0-schema-v2`, #265), `codeReview` (`3.0.0-code-review`, #258), `reuseAudit` (`3.0.0-reuse-audit`, #274) | `project.name` and `project.techStack` typed; `frameworkFiles[key].hash` and `.upstreamHash` (#160, backfilled by `3.0.0-schema-v2`); `mockups` (#265); `orchestration.featureImplement` (#247); `probes.portSource` (#196); `probes.scratchEnvScript` (#197) |

A `*` segment in a schema key (`frameworkFiles.*.pinned`) types every value of the map above it, the way `name[]` types every item of a list; the readers look inside neither, doctor validates both.

## Catalogue

Keys marked **new** are proposed; the rest exist and are listed so the schema starts complete.

### Provisioning a worktree: `.myspec.json` `isolation.provision`

| Key | Type | Default | Issue | Effect |
|---|---|---|---|---|
| `symlink` | list of path or `{path, lockfiles}` | `["node_modules"]` | exists | Link a dependency tree from the main checkout, guarded by lockfiles. |
| `copy` | list of path or `{path, mode}` | `[".eslintcache"]` | exists; **new** object form, #222 | Copy a file or, **new**, a directory. `mode: "clone"` uses a copy-on-write clone where the filesystem supports one (`cp -c` on APFS, `--reflink=auto` on Btrfs/XFS) and falls back to a plain copy. A clone is right for a dependency tree whose autoloader resolves paths from its own location. |
| `clean` | list of glob | `[]` | **new**, #193 | Delete matching files in the new worktree before any check runs, e.g. incremental build caches (`**/*.tsbuildinfo`, `.mypy_cache/**`) so the first check there is cold. |
| `install` | command, or list of `{run, cwd, when}` | none | **new**, #230 | Run after links, copies and cleans. `cwd` is repo-relative (default the root). `when` is a list of repo-relative paths that must all exist for the step to run, such as its lockfile. Each step runs with `MYSPEC_WORKTREE` and `MYSPEC_MAIN_CHECKOUT` exported. A failing step stops provisioning and is reported; it is never retried silently. Runs by default when set (see cost below). |

Polyglot example:

```json
"install": [
  { "run": "composer install --no-interaction", "cwd": "api", "when": ["api/composer.lock"] },
  { "run": "pnpm install --frozen-lockfile --prefer-offline", "when": ["pnpm-lock.yaml"] },
  { "run": "go mod download", "cwd": "worker", "when": ["worker/go.sum"] }
]
```

Interaction with the guards: a tree that `install` built in the worktree is a real directory, not a link, so provision neither links nor records it and the Stop gate has nothing to compare. That is why #236 should merge together with #230: #236 refuses the false pass, and `install` is the supported way to a true one. When a dependency tree holds workspace links that resolve into the main checkout and `install` is unset, provisioning skips that link and prints "set `isolation.provision.install` or run a real install", as it does today for a lockfile change. A workspace config alone skips nothing, so a tree with no such links (a pnpm workspace's Composer `vendor`) is still linked.

`--no-install` on `worktree-provision.sh` skips the install steps, for restricted environments, and prints each step it skipped.

**Cost under parallel tasks.** `feature-implement` provisions every parallel task worktree through `lib/task-worktree.sh create`, which calls `worktree-provision.sh` once per task, one after another, before dispatch, each under the controller's Bash timeout. With `install` set, N parallel tasks mean N installs. Step 2 settles this explicitly rather than leaving it to the default:
- Task worktrees run `install` too. Correctness comes first: a task worktree that links the main checkout's workspace tree is the #229 false pass, and its implementer's checks would describe the wrong tree.
- Step 2 measures one install on a content-addressed or cached store (pnpm store, Composer cache, Go module cache, pip wheel cache), where #211 reports about 11 s, and documents the total for N tasks in `skills/_shared/worktree-provisioning.md`.
- If the total is too slow for a project, the fix is to provision task worktrees concurrently in `task-worktree.sh`, not to skip `install` in them. Any concurrency stays under the controller's Bash timeout, and that timeout is never raised.

### What arms the stop gate: `.myspec.json` `hooks.markCodeChanged`

| Key | Type | Default | Issue | Effect |
|---|---|---|---|---|
| `extraCodeExtensions` | list of extension | `[]` | **new**, #231 | Treat these as code in addition to `CODE_EXT` (e.g. `twig`, `tf`, `proto`). |
| `ignorePaths` | list of glob | `[]` | **new**, #231 | A write to a matching path is recorded as `file`, not `code`, so it never arms the gate by itself. For generated output and scratch directories inside the repo. Loosens the gate, so doctor lists it. |
| `statusDiff` | bool | `true` | #276 | `false` stops the status diff: a Bash call's writes are then only the targets the command scanner reads from its text, so a write through a variable path or an interpreter is missed (docs/stop-gate.md, Session writes). For a checkout where `git status --untracked-files=all` is slow. Loosens the gate, so doctor lists it. |

Removing a default extension is deliberately not offered. A project that wants an extension ignored can ignore the paths that hold it, which keeps the decision visible and scoped.

### Public posts: `.myspec.json` `hooks.guardPublicPosts`

| Key | Type | Default | Issue | Effect |
|---|---|---|---|---|
| `privateIdentifiers` | list of literal or `/regex/` | `[]` | #380 | Names `guard-public-posts.sh` denies in a `gh` issue, PR or comment posted to a different, public repository, besides the ones it derives from the project (origin owner and repo name, branch names, commit SHAs, ticket keys whose prefix the project's branch names or commit subjects use) and the shapes it always checks (session links, home paths, emails, credentials). A literal matches case-insensitively as a whole word; an entry between slashes is an extended regex, for a codename family or another tracker's ticket prefix (`"/OPS-[0-9]+/"`). A project's entries extend the default. A false positive is passed per command with the `MYSPEC_ALLOW_PUBLIC_POST=1` prefix. |

### Checks: `.claude/verification.json`

| Key | Type | Default | Issue | Effect |
|---|---|---|---|---|
| `checks[].paths` | list of glob | none (always runs) | **new**, #232 | Run the check only when a file this session wrote in this checkout (`$MYSPEC_SESSION_FILES`), or a path git reports changed there (uncommitted, or against the base), matches. In a polyglot monorepo, `api/**` scopes the PHP checks and `web/**` the TypeScript ones. Loosens the gate, so doctor lists it, and a required check scoped by `paths` is reported in the stop message when it was skipped. |
| `checks[].knownFailures` | list of `{path, reason}` | none | **new**, #394 | Files that already fail this check on the default branch: `path` a glob as in `paths`, `reason` why (a ticket, say). A failure whose output names a listed file, no file this session wrote and no other file warns instead of blocking, with the check, the entries and their reasons in the stop message; when the check passes, the message says to check the entries on the default branch before removing them. A value that is not a non-empty list of such entries, or one with an entry matching more than half the checkout's files, is ignored and named in the stop message. Loosens the gate, so doctor lists it. Rules and limits: `docs/stop-gate.md`, Known failures. |
| `containers` | map of name → `{mountSource, mountTarget}` | none | **new**, #221 | Describes a container that bind-mounts part of the repo. `mountSource` is repo-relative (usually `.`), `mountTarget` is the absolute path inside the container. |
| `checks[].cwd` | repo-relative path | none (the checkout root) | #250 | The check runs from this directory of the verified checkout, so a package's check needs no `cd` in its command. An absolute value or one with a `..` segment is ignored and named in the stop message. With `runIn`, `MYSPEC_CHECK_WORKDIR` includes it. `$MYSPEC_SESSION_FILES` is relative to it (a file outside it gets `../`); `git diff --name-only` still prints repo-root-relative paths, so a `diffCommand` there adds `--relative` or `cd`s to the root. |
| `checks[].runIn` | container name | none | **new**, #221 | The gate exports `MYSPEC_CHECK_WORKDIR` = `mountTarget` + the path of the checkout's `mountSource` relative to the main checkout's `mountSource` (with `mountSource` `.`, the checkout's own path; with `api`, a worktree's `api/` is never under the main checkout's, so only the main checkout is visible). The command uses it, e.g. `docker compose -p myapp exec -w "$MYSPEC_CHECK_WORKDIR" api make lint`, which is right in the main checkout and in a worktree nested under the mount (`-p` pins the compose project, which compose otherwise names after the worktree directory). When the worktree is not under `mountSource`, the check is refused with "this worktree is not visible inside the container" and never run. A check with `runIn` is trusted to use the workdir and satisfies the #220 refusal; doctor warns when its command passes neither `-w`/`--workdir` nor `MYSPEC_CHECK_WORKDIR`. |

The framework never names a container runtime: the command is the project's, and `MYSPEC_CHECK_WORKDIR` works with Docker, Podman, `nerdctl` or `kubectl exec` alike.

### Worktree guard: `.myspec.json` `isolation`

| Key | Type | Default | Issue | Effect |
|---|---|---|---|---|
| `blockInMain` | list of anchored ERE | the built-in list (see schema) | exists; default #250 | Commands blocked in the main checkout while a session is in worktree mode. The default is the guard's former `HEAVY_PATTERNS`: builds, installs, e2e runs, `lint:fix`, `docker compose exec`, `git push`, `git worktree prune`, for the JS, PHP, Python, Ruby, Rust, Go, JVM (Maven, Gradle), .NET and Make stacks. A project's entries extend it. |
| `ignoreBlockInMain` | list of anchored ERE | `[]` | #250 | Default `blockInMain` entries, by their exact text, that the guard drops. Loosens the gate, so doctor lists it. |
| `allowLinkedModules` | bool | `false` | exists | Read by `worktree-provision.sh` only (#239): link a dependency tree even when its lockfiles differ from the main checkout's, and record it without lockfile hashes, so the Stop gate does not compare them. Loosens the gate. |
| `gateDocs` | bool | `false` | #329 | `require-isolation-decision.sh` asks the develop-vs-worktree question for edits under `aiDir`, `.claude/`, `docs/` and the root agent files too, which are otherwise exempt from it, on every branch. The paths pinned to the main checkout and the visual companion's scratch directory `.myspec/brainstorm/` stay exempt, and so does a gitignored file that is not a link and not under the worktree root (#563). A Bash write is gated where `guard-worktree-context.sh` can name its target before it runs (#348). |
| `protectedBranches` | list of branch-name globs | `[]` | #348 | Branches that count as protected besides the default branch and a detached HEAD, which always do. While the main checkout is on one, the doc paths are asked as if `gateDocs` were true. A project's entries extend the default. |
| `worktreeRoot` | repo-relative path | `.claude/worktrees` | exists | Where worktrees are created. |
| `beforeRemove` | command, or list of commands | none | #726 | Run by `lib/worktree-before-remove.sh` from the main checkout before myspec removes a worktree, read from the caller's checkout when it has a `.myspec.json`, else from the main checkout, never from the worktree being removed: `branch-cleanup.sh --apply` (worktree-clean, housekeep), `task-worktree.sh` merge and discard, and `feature-complete`. `{path}` becomes the worktree's path, shell-quoted; `MYSPEC_WORKTREE` and `MYSPEC_BRANCH` are exported. A failure is reported and the removal goes ahead. For what has no process inside the worktree, such as its containers: `branch-cleanup.sh` already keeps a worktree that a running process has its working directory in. |

### Mockups: `.myspec.json` `mockups`

Written by the `setup` skill's `mockup` blueprint (`blueprints/mockup.md`, Post-generation), read by `feature-mockup`, `feature-mockup-review` and `update`. Absent means no mockup configuration: the skills run their universal guards only. Each key is optional; the blueprint omits the ones answered "none".

| Key | Type | Default | Issue | Effect |
|---|---|---|---|---|
| `extension` | string, dot included | none | exists, #265 | The file extension mockups are written with (`.vue`, `.html`, `.tsx`). |
| `commands.verify` | command | none | exists, #265 | Type-check or lint run over the mockups after each build. |
| `commands.preview` | command | none | exists, #265 | Dev server that serves the mockups for preview. |
| `commands.compileCheck` | command | none | exists, #265 | Per-file compile check against the preview server; `{port}` and `{absPath}` are substituted. |
| `commands.audit` | command | none | exists, #265 | Reuse audit listing shared mockup scaffolding, run before non-trivial chrome is authored. |
| `siblingRoots` | list of path | none | exists, #265 | Repo-relative directories of production components the mockups may import from. |

### Orchestration: `.myspec.json` `orchestration`

| Key | Type | Default | Issue | Effect |
|---|---|---|---|---|
| `featureImplement` | `"controller"` or `"workflow"` | `"controller"` | #247 | How `feature-implement` runs the per-task loop. `controller` is today's behaviour; `workflow` runs it through the plugin workflow `myspec:implement-phase` (`workflows/implement-phase.js`) where the host has the Workflow tool, and falls back to controller mode where it does not. |
| `checkLenses` | list of agent type | `[]` | #675 | Project agents that review each task's diff in workflow mode's check stage, next to the built-in standards and spec-contract check. Each one is told not to edit (give it read-only tools in its agent file), runs on the model its agent file names, has its serious findings re-judged like the built-in check, and is logged as its own stage (`lens-<agent name>`), so `implement-state.sh stages` shows what it catches. Give each lens agent file a `model:` line: without one, the lens runs on the session's model. Each lens adds one agent per task, one more in each fix round only when it had an upheld finding (up to 3 per task), plus one re-judge per serious finding, and nothing limits how many are listed. A lens holds no gate. Controller mode has no per-task check stage and runs no lens; `setup-doctor` warns when lenses are listed there (`check-lenses-inert`, #684). |

### Probes: `.myspec.json` `probes`

The probe runs `feature-plan` writes and `feature-implement` dispatches. Both keys are recorded by the schema since 3.0 so that a project can declare them once. `feature-implement` reads `scratchEnvScript` (#197); `feature-plan` and the probe executor read `portSource` (#196).

| Key | Type | Default | Issue | Effect |
|---|---|---|---|---|
| `portSource` | repo-relative path, or `$NAME` | none | #196 | Where a probe takes its dev-server ports from instead of literal ports in the plan: a file holding the per-checkout port slots, or the environment variable that holds them. `feature-plan` names it on each probe block's Ports line and writes ports as `$<slot>`; the probe executor resolves the slots in its own checkout. Unset, probes keep the Target line's literal address. |
| `scratchEnvScript` | repo-relative path | none | #197 | A script that provisions the scratch environment a probe run needs (database, cache, buckets), reused across probe runs instead of rebuilt by each one. `feature-implement` passes it to the probe executor, which runs it from the checkout root before the first probe that writes; a non-zero exit makes the writing probes BLOCKED. Unset, the executor builds the scratch environment from the Scratch env line as before. |

### Visual questions: `.myspec.json`

| Key | Type | Default | Issue | Effect |
|---|---|---|---|---|
| `visualQuestions` | `"off"` or `"auto"` | `"off"` | **new** | `auto` sends visual questions (layouts, UI states, colors, spacing, typography, an option that needs ASCII art) through `/myspec:visualize-options` in the browser instead of AskUserQuestion or a question in its reply, has the agent offer "Show in Visual Buddy" on questions that are only partly visual, and shows diagrams, graphs and visual results in Visual Buddy instead of linking files ([Visual Buddy guide](../website/visual-buddy.md)). The behaviour is the always-loaded rule `.claude/rules/visual-questions.md`, a manifest entry with the condition `when: {"visualQuestions": "auto"}`: installed, refreshed, pinned and drift-checked like any rule while the setting is `auto`, deleted by `update` (unless pinned) while it is not. `/myspec:setup visual-questions` sets the key; `update` asks once when it is absent. |

### Deferred

These came up during triage and are not in this round, because no issue has shown a project that needs them yet: an allowlist for `no-absolute-paths` (#234 chose file-kind scoping instead), `allowInMain` carve-outs for the worktree guard, and per-check environment variables. They fit the same layers and schema if they are needed later.

## Reading settings

A new helper, `lib/myspec-config.sh get <dotted.key> [--root <checkout>]`, prints the effective value as JSON after merging the layers in order, and `lib/myspec-config.mjs` does the same for lib scripts. Settings are read from the checkout itself, so a branch that changes a setting is verified with its own setting. Hooks read JSON with `jq`, or with Node.js 18 or later when jq is missing (`lib/json-read.mjs` and `lib/myspec-config.mjs`, #830).

The schema lives in `lib/myspec-config.schema.json`. Hooks don't validate at runtime; they read with defaults and name an unreadable key. Validation is doctor's job.

## Visibility: doctor (#233)

- `setup-doctor schema` validates `.myspec.json` and `verification.json` against the schema: unknown keys (with a near-miss suggestion), wrong types, and `runIn` naming an undefined container are reported, and so are a glob the readers would skip and an `install` step whose `cwd` does not exist. The doctor names no key: the schema's `format` (`glob`, `dir`), `refersTo` and `itemOf` fields say what to check (`itemOf`: an `isolation.ignoreBlockInMain` entry that is not, by exact text, an entry of the effective `isolation.blockInMain` warns, since it removes nothing), and `name[]` / `name[].field` entries type the items of a list. A wrong type and an undefined reference are errors, because the readers drop the value and the stop gate refuses the check. The other findings are warnings.
- A new `setup-doctor settings` surface prints every key that differs from its default, its value and its layer, and marks the ones the schema flags `loosens`. Keys flagged `bookkeeping` are left out. `/myspec:doctor` includes it, so a reviewer of a consumer project sees the effective policy in one place.

## #226: how `work-isolation.md` loads

Decision proposed: **split it.**

- An always-loaded core of about 150 tokens: the user chooses develop or worktree before the first source edit, two hooks enforce it, and a block message says what to do and where the full procedure is.
- The core keeps #237's rule that a session learns its id only from a block message, never from guessing at the newest session log.
- The procedure (worktree creation, provisioning, `git -C`, finishing) moves to a reference file that the block messages and the isolation-related skills cite. It is read when it's needed, not on every session.
- The reference file is a new framework file, and a framework file's name is a contract (maintainer/conventions.md "Config contracts"). It gets its own manifest entry with its install destination, `init` and `update` install it, and `update` gives existing projects the new file plus the shortened rule in one run.

Why not the other two options:
- **Always load:** about 1,100 tokens in every session of every project, while `rules/workflow.md` and `rules/memory-system.md` already sit at the 1,000-token budget (#185). The enforcement is in the hooks, so most of the text is procedure that is only needed once a block fires.
- **Globs derived from the topology file:** `backbone.yml` is optional and often stale, so the generated globs would miss directories in exactly the projects that need them, and writing project-specific globs into a framework-owned rule recreates the pinning problem. No directory list is ever complete across stacks: the misses #226 reports (`config/`, `plugins/`, `middleware/`, `bin/`, `scripts/`) are ordinary in one ecosystem and absent in the next.

This is independent of the settings work and can land as its own PR.

## Rollout

Each step is one PR. Steps 2 to 4 touch disjoint files and run in parallel once step 1 has merged.

| Step | Issues | Files | Notes |
|---|---|---|---|
| 1. Reader and schema | — | `lib/myspec-config.{sh,mjs}`, `lib/myspec-config.schema.json`, tests | Foundation, no behaviour change. Project and session layers only. |
| 2. Provisioning | #230, #222 (clone and directory copy), #193 (`clean`) | `lib/worktree-provision.sh`, `skills/_shared/worktree-provisioning.md`, tests | Merge #236 together with this. |
| 3. Checks | #232, #221 | `hooks/verify-before-stop.sh`, `templates/verification.json`, `docs/stop-gate.md`, tests | After #236, which edits the same check loop. |
| 4. Code-change detection | #231 | `hooks/mark-code-changed.sh`, tests | |
| 5. Doctor | #233 | `lib/setup-doctor.mjs`, `skills/doctor/SKILL.md`, tests | Last, because it validates everything above. |
| — | #226 | `framework-files/rules/work-isolation.md`, the new reference file and its `framework-files/manifest.json` entry, hook block messages | Independent; can run alongside step 1. |

Examples for every step pair at least two stacks, and none names a port.

## Decisions

The review on #238 settled the four open questions:

1. **Local layer: deferred.** Ship the framework, project and session layers only, with a reader that takes an ordered layer list so a machine layer can be added later.
2. **#226: split** `work-isolation.md`. The new reference file gets a manifest entry, and the always-loaded core keeps the rule that the session id comes only from a block message.
3. **`install` runs by default when set.** Task worktrees run it too, and step 2 measures and documents the per-task cost. Speed problems are fixed with concurrent provisioning, never by skipping the install.
4. **No removal of default code extensions.** `ignorePaths` covers it: `**/*.sql` removes an extension in effect, and doctor lists it.
