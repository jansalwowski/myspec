# myspec

Specification-Driven Development framework for Claude Code. Provides skills for feature workflows, memory system, ideas pipeline, and project scaffolding.

**Documentation:** https://jansalwowski.github.io/myspec/ (start with the [quickstart](https://jansalwowski.github.io/myspec/quickstart/)).

## Installation

Requirements — the host floor (raising it is a major, RELEASING.md "Breaking changes"):

- **Claude Code 2.1.288 or later.** The milestone probe gate dispatches the plugin agent `myspec:probe-executor`, whose `disallowedTools` removes Edit, Write, NotebookEdit and Agent. 2.1.288 is the release where a plugin agent spawned by name in agent teams runs with its own `disallowedTools` ("Fixed agent teams: a plugin-defined agent spawned by name now runs with its own prompt, tools, disallowedTools and effort instead of the defaults" in the [changelog](https://github.com/anthropics/claude-code/blob/main/CHANGELOG.md)). Agent-tool subagent dispatch already enforced it from 2.1.78 ("Added `effort`, `maxTurns`, and `disallowedTools` frontmatter support for plugin-shipped agents"; 2.1.119 for `--print`), and the agent's `omitClaudeMd` needs 2.1.271. The hooks run from the plugin's `hooks.json` with `${CLAUDE_PLUGIN_ROOT}` (2.0.12, "Plugin System Released" in the [changelog](https://github.com/anthropics/claude-code/blob/main/CHANGELOG.md)), answer PreToolUse with `hookSpecificOutput.permissionDecision` alone (1.0.59, "Exposed PermissionDecision to hooks"; the top-level `decision`/`reason` pair is the deprecated PreToolUse spelling and is no longer printed) and read `stop_hook_active` from the Stop payload ([hooks reference](https://code.claude.com/docs/en/hooks); no changelog entry). Those hook requirements top out at 2.0.12; the agent's 2.1.288 is the highest requirement, so it is the floor. The behavioural eval suite is maintainer-only and needs `claude plugin eval` (2.1.269, `evals/README.md`); that is not a consumer requirement.
- **git 2.31 or later** (`git rev-parse --path-format=absolute`, #253). Below it the hooks resolve those paths themselves and keep working, but `memory-claim-id.sh` and the memory and friction-scan scripts need it.
- **jq 1.6 or later** (the settings reader uses `jq --rawfile`). Without jq, the hooks run with Node.js 18 or later in its place, with the same results. Some scripts that skills run still need jq: `lib/verify-suite.sh`, `/myspec:housekeep`, the pull request lookups of branch cleanup and `isolation.beforeRemove`. Without either tool every hook is off. A SessionStart hook warns once per session when jq is missing or older than 1.6, with the install command for your OS, and `/myspec:doctor` and `/myspec:bootstrap` report it as an error.
- **Node.js 18 or later** (the scripts use Node.js 17 features such as `Object.hasOwn`; Debian and Ubuntu LTS `apt` packages are older, so install it from https://nodejs.org/en/download). myspec's helper scripts (`lib/*.mjs`) are written in JavaScript. Your project does not need to use JavaScript: Node.js only runs myspec's own scripts.
  - These skills stop without Node.js: `init`, `update`, `memory-create` (and so `memorize` and `session-complete`), `memory-optimize`, `memory-preflight`, `doctor`, `backbone-sync`, `feature-complete`, `feature-decompose`, `feature-spec-sync`, `feature-status-audit`, `feature-verify`, and the flow mode of `feature-mockup`.
  - The hooks run on bash, git and jq. Without Node.js they keep working, but the stop gate skips the memory and setup conformance checks, and session metrics are not recorded. The same SessionStart hook warns when Node.js is missing or older than 18.

### How the hooks run

The framework hooks (the work-isolation guards, session tracking, frontmatter validation, the stop gate, field metrics, the slow check watch, and a guard that stops a `gh` post to a different public repository from naming this project's repo, branches or commits) run from the plugin: `hooks.json` at the repository root is declared in `.claude-plugin/plugin.json`, Claude Code merges it with the project's own `.claude/settings.json` hooks while the plugin is enabled, and every hook finds its helpers under `${CLAUDE_PLUGIN_ROOT}/lib`. Nothing is copied into a project's `.claude/hooks/` or `.claude/lib/` (that was the 2.x layout; `/myspec:update` retires those copies to `.claude/state/retired-3.0/` and unwires them), so a hook fix ships with the plugin version and reaches every project at once. A teammate without the plugin gets no gates, as they already got no skills. `frameworkVersion` in `.myspec.json` now covers only the rules and the `${aiDir}` files `init` and `update` write.

The stop gate reads the project-level verification config at `.claude/verification.json` when it exists. A repo whose lint or type-check is already red on the default branch gives that check a `diffCommand`: the gate runs it in place of `command`, with `$MYSPEC_BASE_REF` exported as the merge base with the default branch, so the check covers what the branch changed instead of blocking on pre-existing debt. A test suite whose failing files are known and tracked lists them under the check's `knownFailures`, each with a glob and a reason: a failure that names only those files, and none the session wrote, warns instead of blocking, and when the check passes the stop message says to check the entries on the default branch before removing them.

The gate runs only after the session wrote code, and it verifies each checkout of the repository the session wrote in, so a linked worktree edited from the main checkout gets verified. Reading, grepping or running a file doesn't count, and neither does a write in another repository. When several sessions share one checkout, the checks can fail on another session's uncommitted work. A failure that names only files this session didn't write becomes a warning. Any other failure still blocks, and the block lists the uncommitted changes that aren't the session's. Each check also gets `$MYSPEC_SESSION_FILES`, one path per line relative to the directory the check runs from (the root, or its `cwd`), for a per-file linter that should cover only the files this session wrote, and `$MYSPEC_SESSION_FILES_FILE`, a file with the same list. A list of 100000 bytes or more is only in the file: the variable is not set, and a note says so. Rules and known limits: [`docs/stop-gate.md`](docs/stop-gate.md).

Each check runs under a 120 s cap, and the whole stop, every check in every checkout, under a 300 s budget: a check the budget leaves no time for is reported as not run, and the stop blocks. `MYSPEC_GATE_BUDGET_SECONDS` lowers the budget and cannot raise it. At the cap the gate kills the check's process group on this machine, and nothing else. Work a check runs in a container or on another host (`docker exec`, `docker compose exec`, `kubectl exec`, `ssh`) keeps running after its client dies, and the next stop starts another run on top of it (issue #147). Give such a check a `cleanup` command. The gate runs it after a timeout, under its own 30 s cap, with the same `$MYSPEC_CHECK_RUN_ID` the check saw:

```json
{
  "name": "Test",
  "command": "docker compose exec -T -e MYSPEC_CHECK_RUN_ID <service> sh -c 'echo $$ > \"/tmp/$MYSPEC_CHECK_RUN_ID.pid\"; exec <test command>'",
  "cleanup": "docker compose exec -T -e MYSPEC_CHECK_RUN_ID <service> sh -c 'kill -TERM -\"$(cat \"/tmp/$MYSPEC_CHECK_RUN_ID.pid\")\"'",
  "required": true
}
```

The exec'd shell leads its own process group in the container, so `kill -TERM -<pid>` also stops the runner's workers. Write it without `--`, which BusyBox `kill` rejects.

### Add the marketplace (once per machine)

```
/plugin marketplace add jansalwowski/myspec
```

### Install the plugin

```
/plugin install myspec@myspec-marketplace
```

### Initialize a project

```
/myspec:init
```

This starts an interactive wizard that creates `.myspec.json`, scaffolds the AI documentation directory, and writes the framework rules and the verification config. The hooks need no setup: the plugin runs them.

### Local development

```bash
claude --plugin-dir /path/to/myspec
```

Use `/reload-plugins` after making changes.

Run `scripts/install-git-hooks.sh` once per clone. It sets up two hooks:

- **pre-commit:** lints staged skills, staged `lib/` JS with ESLint, and staged `hooks/` and `lib/` shell scripts with ShellCheck. ESLint and ShellCheck are each skipped with a notice when they can't run.
- **pre-push:** runs the eval cases for the skills you changed. These evals run on your Claude Code login and only report; they never block the push. Skip them with `MYSPEC_SKIP_EVALS=1`.

See [evals/README.md](evals/README.md) and the Quality gates section of [maintainer/conventions.md](maintainer/conventions.md#quality-gates).

## Visual Buddy

When something is easier to see than to read (layouts to pick between, an architecture diagram, a graph, the images a spike just rendered), the agent can put it in **Visual Buddy**, a local browser tab beside the conversation. `/myspec:brainstorm` offers it when it helps; `/myspec:setup visual-questions` turns it on across every skill. Guide with screenshots and examples: [Visual Buddy](https://jansalwowski.github.io/myspec/visual-buddy/).

## Skills Reference

Six maintenance skills start only when you type them: `/myspec:init`, `/myspec:update`, `/myspec:housekeep`, `/myspec:session-clean`, `/myspec:worktree-clean` and `/myspec:memory-sanitize`. They set `disable-model-invocation: true`, so their descriptions stay out of Claude Code's skill listing, which has a fixed budget. The agent can name them, but it cannot run them for you.

| Skill | Purpose |
|-------|---------|
| **Project Setup** | |
| `/myspec:init` | Initialize myspec in a new project |
| `/myspec:update` | Update framework files to latest version |
| `/myspec:setup <type>` | Generate project-specific files from guided wizards (backbone, claude-md, conventions, mockup, index-md, workflow, pre-flight, anti-patterns, visual-questions) |
| `/myspec:bootstrap` | Load project context, memory indexes, and active session at session start |
| **Feature Workflow** | |
| `/myspec:feature-discover` | Reverse-engineer an undocumented feature from existing code into discovery.md (+ optional spec.md / tech-spec.md) ([examples](examples/skills/feature-discover.md)) |
| `/myspec:feature-quick` | Build a medium change in one session: a few questions, a one-page spec, one approval, then tests and code ([examples](examples/skills/feature-quick.md)) |
| `/myspec:feature-requirements` | Turn rough or ticket-only requirements into a short brief (`spec.md` with `stage: brief`) and challenge what is vague or missing, before mockups or the full spec ([examples](examples/skills/feature-requirements.md)) |
| `/myspec:feature-spec` | Create feature specification (spec.md + dependencies.md); optional step adds scenarios.md + seed.json; completes a brief-stage spec in place |
| `/myspec:feature-decompose` | Split large feature into sub-features |
| `/myspec:feature-spec-review` | Validate spec for completeness and consistency |
| `/myspec:cross-spec-validation` | Check spec against related specs for contradictions and broken contracts |
| `/myspec:feature-mockup` | Build spec-validation UI mockups under `${aiDir}/features/{feature}/mockups/` — technology-agnostic; stack config via `/myspec:setup mockup`; `--flow` builds every screen of a multi-step flow from `flow.yml` and checks the links and data between them ([examples](examples/skills/feature-mockup.md)) |
| `/myspec:visualize-options` | Visual AskUserQuestion: one [Visual Buddy](https://jansalwowski.github.io/myspec/visual-buddy/) screen with each option's preview side by side (phone-width toggle); Submit returns the pick in AskUserQuestion's shape. Show mode puts a diagram, graph or visual result on screen instead of a file path ([examples](examples/skills/visualize-options.md)) |
| `/myspec:feature-mockup-review` | Audit mockups for UX issues, scope creep, loose ends, missing states, content edge cases, and project hard-guard violations ([examples](examples/skills/feature-mockup-review.md)) |
| `/myspec:feature-tech-spec` | Create technical design from approved spec |
| `/myspec:feature-tech-spec-review` | Review tech-spec for implementability and pattern conformance |
| `/myspec:feature-plan` | Create execution-ready implementation plan from tech-spec: milestones, phases, parallel groups, per-task spec contracts and interfaces |
| `/myspec:feature-implement` | Execute implementation plan by dispatching one implementer subagent per task, reviewing at every phase boundary, and closing with a holistic full-diff review (a one-phase plan gets one review that does both) |
| `/myspec:feature-implement-review` | Independently audit that the built code fulfills the spec and plan (traceability + behavioral); writes conformance-report.md and routes findings — never edits code |
| `/myspec:feature-update` | Change an already-implemented feature, or the scope of a plan in progress |
| `/myspec:feature-verify` | Verify feature implementation matches spec |
| `/myspec:feature-status-audit` | Batch-audit the whole feature manifest against on-disk docs (`lib/feature-status-audit/audit.mjs`) |
| `/myspec:feature-complete` | Mark feature done, update docs |
| `/myspec:feature-spec-cleanup` | Move technical content from spec to tech-spec |
| `/myspec:feature-spec-sync` | Detect and fix documentation drift |
| **Memory System** | |
| `/myspec:memory-preflight` | Pre-work checks across all memory types |
| `/myspec:memory-create` | Create typed memory (procedural/semantic/episodic) |
| `/myspec:memory-lookup` | Search memories for solutions |
| `/myspec:memorize <content>` | One-shot capture of an explicit user-provided fact or rule into a typed memory ([examples](examples/README.md)) |
| `/myspec:memorify` | Scan the current conversation, surface candidates, and save approved ones as memories ([examples](examples/README.md)) |
| `/myspec:session-start` | Start tracked work session |
| `/myspec:session-complete` | Archive session, extract memories, report repeated friction and whose side it is on ([docs/friction-report.md](docs/friction-report.md)) |
| `/myspec:session-clean` | Sweep dangling auto-created sessions in `.claude/state/sessions/` — deletes empty, archives substantive, never touches the running agent's own session ([examples](examples/skills/session-clean.md)) |
| `/myspec:memory-sanitize` | Audit the user-level auto-memory store in `<config_dir>/projects/` (`$CLAUDE_CONFIG_DIR`, default `~/.claude`): triage entries (keep/drop/promote/merge/compress/conflict), grep for live citations before any delete, compress bloated bodies against the length caps in `.claude/rules/memory-system.md`, supersede contradictions non-destructively, never auto-promote or auto-rewrite ([examples](examples/skills/memory-sanitize.md)) |
| **Ideas Pipeline** | |
| `/myspec:idea-intake` | Process new idea into priority queue |
| `/myspec:idea-process` | Convert idea to feature specification |
| **Utilities** | |
| `/myspec:brainstorm` | Explore a problem space before committing to a spec; offers [Visual Buddy](https://jansalwowski.github.io/myspec/visual-buddy/) for mockups, diagrams and visual results |
| `/myspec:playbook` | Run a saved order of stages (a playbook: skills, your own prompt steps, gates, loops with limits), resume it in a new session, draw it, write one, let subagents run one each when you name it, open the PR at the end with `--pr`, or extract one from a session ([guide](https://jansalwowski.github.io/myspec/playbooks/), [examples](examples/skills/playbook.md)) |
| `/myspec:research` | Sourced research on a question: a short brief, parallel search agents, a verifier that never sees the draft, and an answer with confidence per claim. Pins versions from the lockfile for code questions ([examples](examples/skills/research.md)) |
| `/myspec:root-cause-debugging` | Systematic 4-phase debugging methodology with 3-attempt escalation rule |
| `/myspec:skill-verify` | Verify a skill file follows optimization guidelines |
| `/myspec:backbone-sync` | Audit the project topology file against the repo in both directions — stale entries, undocumented workspace members and commands, git-backed liveness signals (`lib/backbone-audit/audit.mjs`) — then fix it. Refuses to run rather than half-read unsupported YAML, and names every check that could not run instead of reporting clean |
| `/myspec:worktree-clean` | Clean up git worktrees after feature branches |
| `/myspec:housekeep` | Everyday sweep in one script call, no prompts: merged branches and worktrees not in use, session state older than 24h, brainstorm sessions idle 7 days; counts what needs judgement and names the skill for it. A SessionStart hook nudges after 7 days ([examples](examples/skills/housekeep.md)) |
| `/myspec:doctor` | Health check of every agent-facing surface, in three tiers: `lib/setup-doctor.mjs` for the mechanical checks (~1s, no model), one surface on request, or the full six-surface audit (CLAUDE.md + rules, skills/agents, `${aiDir}` docs, memory tree, hooks + harness config, feature manifest) with approval-gated fixes as grouped PRs |

## Configuration

`.myspec.json` at project root:

```json
{
  "aiDir": ".ai",
  "frameworkVersion": "<current plugin version>",
  "project": {
    "name": "Project Name",
    "techStack": "PHP 8.3, Laravel 11, PostgreSQL"
  },
  "migrations": [
    "3.0.0-code-review",
    "3.0.0-plugin-hooks",
    "3.0.0-reuse-audit",
    "3.0.0-memory-registry",
    "3.0.0-schema-v2",
    "3.1.0-doc-status",
    "3.12.0-memory-index-block"
  ]
}
```

`init` copies `frameworkVersion` and `migrations` from `framework-files/manifest.json` at run time. `aiDir` is required, stored without a trailing slash, and defaults to `.ai`. Every key the file may hold, with its type, default and the issue behind it, is in `lib/myspec-config.schema.json` (schema version 2 since 3.0; a key rename or removal bumps it and ships a migration, an added key does not — [docs/project-settings-design.md](docs/project-settings-design.md), Schema version); `/myspec:doctor` reports a key the schema does not list.

A project that deliberately customizes a framework-owned file pins it, so `update` skips it instead of reverting the local edits:

```json
"frameworkFiles": {
  "rules/workflow.md": {
    "pinned": "locally compressed to halve always-loaded context"
  }
}
```

The key is the manifest key, not the destination path. Pinning is the project's decision — `update` reports pinned files and never adds or clears a pin itself. After adding a pin, run `node "<plugin dir>/lib/pin-reconcile.mjs" --record "rules/workflow.md"` from the project root: it records `hash` (the file) and `upstreamHash` (the plugin copy) on the pin, and `update` then tells a pin the project still edits from one whose edit upstream absorbed (`drop`) or that upstream moved under (`review`). `update` backfills the hashes of a pin that has none.

An optional `isolation` block configures the work-isolation hooks; every key has a default:

```json
"isolation": {
  "worktreeRoot": ".claude/worktrees",
  "allowLinkedModules": false,
  "blockInMain": [],
  "ignoreBlockInMain": [],
  "provision": { "symlink": ["node_modules"], "copy": [".eslintcache"] }
}
```

`allowLinkedModules` makes `worktree-provision.sh` link a dependency directory even when its lockfiles differ from the main checkout's, and record the link without lockfile hashes, so the Stop hook does not compare them (for repos whose worktrees share one tree by design); `blockInMain` adds command patterns (anchored EREs) to the ones the Bash guard blocks in the main checkout while a session works in a worktree, whose default list in `lib/myspec-config.schema.json` covers builds and installs across the common stacks, and `ignoreBlockInMain` drops a default pattern by its exact text; `provision` is what `worktree-provision.sh` links and copies into a new worktree.

A `symlink` entry is a path string or an object naming the lockfiles that pin it; `"lockfiles": []` marks an entry unguarded:

```json
"symlink": ["node_modules", ".env", { "path": "deps", "lockfiles": ["deps.lock"] }]
```

A string entry whose basename is a well-known dependency directory takes its lockfiles from a built-in map — `node_modules` (npm, Yarn, pnpm, Bun lockfiles), `vendor` (`composer.lock`, `Gemfile.lock`, `go.sum`), `vendor/bundle` (`Gemfile.lock`), `.venv` / `venv` (`poetry.lock`, `Pipfile.lock`, `uv.lock`, `pdm.lock`, `requirements*.txt`) — matched beside the entry and at the repo root; a `*` stays within one directory. Any other string entry is unguarded. Provisioning skips an entry whose lockfiles the branch changed against `--base` or that differ from the main checkout's, and a tree that loads the project's own source from the main checkout (a Composer `vendor`, a `.venv` with an editable install, a tree holding workspace links such as an npm, Yarn, pnpm or Bun workspace package or a Composer path repository): through a link, checks would run the main checkout's code. It records what it linked, with each lockfile's hash, in the worktree's `.claude/state/provision.json`; the Stop hook blocks when a recorded lockfile changed, a lockfile that was absent at provisioning appeared, or a recorded link moved, and says to rerun provision. A link provision did not make is reported by `/myspec:doctor` (`link-unrecorded`), not blocked.

When a session ends, a hook records one line per skill run in `.claude/state/metrics/runs.jsonl`: time, tokens, subagents, hook blocks and fix rounds. The file is gitignored, stays on your machine, and stores no prompt or file content. `/myspec:doctor` summarises it. To turn recording off, set `"feedback": { "metrics": false }`, `MYSPEC_DISABLE_METRICS=1` or `DO_NOT_TRACK=1`. See [docs/field-metrics.md](docs/field-metrics.md), which also covers opt-in OpenTelemetry.

While work goes on, a hook records each test, lint or type-check command that runs for 30 seconds or longer, in `.claude/state/slow-checks.tsv`, shared by all sessions and worktrees of a checkout. When a check takes 2 minutes or longer for the second time, or much longer than before, the agent that ran it gets one note with the numbers. `/myspec:bootstrap` names the worst ones. To turn it off, set `"feedback": { "healthWatch": false }` or `MYSPEC_DISABLE_HEALTH_WATCH=1`; `"slowCheckSeconds"` changes the 2 minutes. See [docs/health-watch.md](docs/health-watch.md).

`frameworkVersion` is kept in lockstep across `framework-files/manifest.json`, `.claude-plugin/plugin.json`, and `.claude-plugin/marketplace.json` (with matching git `ref`). Use `./scripts/bump-version.sh X.Y.Z` to update all three in one shot; see [RELEASING.md](RELEASING.md) for the full release workflow.

## Auto-setup for team repos

Add to your project's `.claude/settings.json`:

```json
{
  "extraKnownMarketplaces": {
    "myspec-marketplace": {
      "source": {
        "source": "github",
        "repo": "jansalwowski/myspec"
      }
    }
  },
  "enabledPlugins": {
    "myspec@myspec-marketplace": true
  }
}
```

## Updating

After updating the plugin (`/plugin marketplace update`), run in each project:

```
/myspec:update
```

This updates framework-owned files while preserving your project customizations. Since 2.0 it also runs the one-shot migrations listed in the manifest (recorded in `.myspec.json` `migrations`) and deletes files the framework retired. Since 3.0 it removes the framework hook entries a 2.x install wrote to `.claude/settings.json` and moves the `.claude/hooks/` and `.claude/lib/` copies to `.claude/state/retired-3.0/` (the `3.0.0-plugin-hooks` migration): the plugin runs the hooks itself.

**Upgrading to 3.0:** see [docs/upgrading-to-3.0.md](docs/upgrading-to-3.0.md). 3.0 migrates from 2.12.0 or later; a project on an older version runs the 2.12 update first (check out the plugin at tag `v2.12.0`, start Claude with `--plugin-dir` pointing at it, run `/myspec:update`, then return to the current plugin). A 1.x project steps through `v1.28.0` and then `v2.12.0`; [docs/upgrading-to-2.0.md](docs/upgrading-to-2.0.md) covers the 2.0 step.

## Framework rules shipped to `.claude/rules/`

`init` (first-time) and `update` (subsequent) install eight rule files into the consuming project's `.claude/rules/` directory. Three load on every turn (`workflow.md`, `memory-system.md`, `work-isolation.md`); the other five carry `paths:` frontmatter and load only for matching work:

| File | Governs |
|------|---------|
| `workflow.md` | Code generation policy, the feature pipelines, where new docs go |
| `feature-docs.md` | Feature doc layout, the status state machine, the sub-feature convention; loads for `${aiDir}/features/**` |
| `memory-system.md` | Project-level memory (`${aiDir}/memory/` — sessions, procedural/semantic/episodic). Triggers and session lifecycle. |
| `ideas.md` | Ideas pipeline (intake → priority → processing) |
| `skill-optimization.md` | Skill-authoring meta-rules (frontmatter, naming, token efficiency) |
| `paths.md` | Path portability — `${aiDir}` placeholder, `<repo_root>`/`<encoded_cwd>` forms, no absolute paths in shared artifacts |
| `skill-self-test.md` | Skill `dependencies:` validation (declared packages/paths must exist) |
| `work-isolation.md` | The develop-vs-worktree contract in about 150 tokens: the user decides before the first source edit, two hooks enforce it, and the session id comes only from a block message. The procedure (the question, worktree creation and provisioning, promotion of develop-mode work to a PR) is `${aiDir}/work-isolation.md`, which the block messages cite |

The harness-managed **user-level** auto-memory store (`<config_dir>/projects/<encoded_cwd>/memory/`) sits outside the repository, where no `paths:` glob can reach it, so `memory-system.md` carries its always-needed core (length caps per type, the pre-write ADD/UPDATE/NO-OP check) and `${aiDir}/auto-memory-style.md` the rest (keep and cut lists, conflict resolution), which `/myspec:memory-sanitize` reads.

## Directory Structure (in consuming projects)

```
.myspec.json                    # Config file (aiDir, topologyFile, frameworkVersion, project, isolation)
.claude/state/                  # Gitignored per-checkout state: sessions/ (live logs and state files), memory-ids.json, metrics/, retired-3.0/ (2.x hook and lib copies update moved aside)
backbone.yml                    # Project topology file (generated by /myspec:setup backbone)
${aiDir}/                       # AI documentation directory (.ai or ai)
  features/index.yaml           # Feature manifest
  memory/                       # Memory system (indexes, typed memories, sessions/archive)
  .templates/                   # Session/memory templates (dot-dir)
  ideas/                        # Ideas pipeline
  conventions/                  # Project coding standards
  decisions/                    # Architecture decision records
  plans/                        # Implementation plans
  anti-patterns.md              # Framework anti-pattern index (project section appended by setup)
  pre-flight.md                 # Pre-work checklist
  work-isolation.md             # Develop-vs-worktree procedure the isolation hooks cite
  auto-memory-style.md          # Keep/cut list for user-level auto-memory entries
  INDEX.md                      # Documentation index
```
