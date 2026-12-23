---
name: "init"
description: "Set up myspec in a project for the first time."
disable-model-invocation: true
---

# Init

**Announce at start:** "Initializing myspec in this project."

Interactive setup wizard. Run this once per project.

## Workflow

### Step 1: Check for Existing Setup

Check if `.myspec.json` already exists in the project root.

→ If it exists: warn user — "myspec is already initialized in this project. Run the `update` skill to update framework files. Continue anyway? (y/n)"
→ If no: proceed.

### Step 2: Discovery Questions

Ask these **one at a time** and wait for each answer:

1. **Project name**
   "What is the project name?"

2. **Tech stack**
   "What is the tech stack? (e.g., 'Node.js + TypeScript, PostgreSQL, REST API' or 'Python + Django, MySQL, GraphQL')"

3. **AI documentation directory**
   "Where should the AI documentation directory live? (default: `.ai`, alternatives: `ai`, `docs/ai`, `spec`)"
   → Default to `.ai` if user presses Enter. Store it without a trailing slash.

4. **Verification commands** (ask in one message)
   "What are your project's verification commands? Leave empty to configure later.
   - Lint command (e.g., `npm run lint`, `pnpm lint`, `ruff check .`):
   - Type-check command (e.g., `npx tsc --noEmit`, `pnpm typecheck`, or leave empty):
   - Test command (e.g., `npm test`, `pnpm test`, `pytest`):"

5. **Harness config**
   "Set up the framework rules and the verification config under `.claude/`? (y/n, default: y)
   This writes `.claude/rules/` (the always-loaded framework rules) and `.claude/verification.json` (what the stop gate runs), and gitignores `.claude/state/` and `.claude/worktrees/`.

   The hooks themselves need no setup: the plugin runs them from its own `hooks.json` wherever it is enabled —
   - Work-isolation gate (asks develop vs worktree before the first source edit; blocks main-checkout builds and branch mutations while a session works in a worktree)
   - Session tracking (creates a live log in `.claude/state/sessions/` on the first code edit)
   - Frontmatter validation (enforces YAML frontmatter on AI docs)
   - Verification on stop (runs lint/tests before agent completes)
   - Field metrics on session end (per-skill counts and timings in gitignored `.claude/state/metrics/`, never uploaded; opt out with `"feedback": { "metrics": false }` or `DO_NOT_TRACK=1`)

   A teammate without the plugin gets none of them (and none of the skills)."

### Step 3: Create `.myspec.json`

First resolve the plugin directory (needed here and in Steps 4–5):
1. `$CLAUDE_PLUGIN_ROOT` if set.
2. Else the directory containing this `SKILL.md`, walking up until a sibling `framework-files/manifest.json` is found.

Read `framework-files/manifest.json` from the plugin directory. Let `{VERSION}` be its `frameworkVersion`.

Write `.myspec.json` at project root:

```json
{
  "aiDir": "{aiDir from step 2}",
  "frameworkVersion": "{VERSION}",
  "project": {
    "name": "{name from step 2}",
    "techStack": "{techStack from step 2}"
  },
  "migrations": {the manifest's `migrations` array, copied verbatim}
}
```

A fresh install already has the shape every one-shot migration produces, so recording them all is what stops `update` from running them here. Do not write a `frameworkFiles` block: since 2.0 it holds pins only, and a project adds a pin by hand when it customizes a framework file. The `setup` skill may later add a `"topologyFile"` key (blueprint `backbone`) — do not add it here.

### Step 4: Scaffold Documentation Directory

Create the `${aiDir}/` tree below with one command from the project root. It writes every file that does not exist yet, keeps the rest, and prints one `wrote` or `kept` line per file:

```bash
node "${CLAUDE_PLUGIN_ROOT}/lib/aidir-render.mjs" install aidir
```

Never copy or render these files one at a time or in a shell loop: zsh does not split an unquoted list, so such a loop writes empty files. The tree it writes, with each source:

```
${aiDir}/
  features/
    index.yaml         ← from scaffolding/features/index.yaml
  memory/
    index.md           ← from scaffolding/memory/index.md
    procedural/
      index.md         ← from scaffolding/memory/procedural/index.md
    semantic/
      index.md         ← from scaffolding/memory/semantic/index.md
    episodic/
      index.md         ← from scaffolding/memory/episodic/index.md
    sessions/
      archive/
        .gitkeep            ← empty file   (live logs go to .claude/state/sessions/, created by the hook)
  .templates/
    session-log.md          ← from framework-files/templates/session-log.md
    memory-procedural.md    ← from framework-files/templates/memory-procedural.md
    memory-semantic.md      ← from framework-files/templates/memory-semantic.md
    memory-episodic.md      ← from framework-files/templates/memory-episodic.md
  ideas/
    INTAKE-INSTRUCTIONS.md      ← from scaffolding/ideas/INTAKE-INSTRUCTIONS.md
    PRIORITY-LISTING.md         ← from scaffolding/ideas/PRIORITY-LISTING.md
    PROCESSING-INSTRUCTIONS.md  ← from scaffolding/ideas/PROCESSING-INSTRUCTIONS.md
    processed/
      .gitkeep              ← empty file
  conventions/
    .gitkeep
  decisions/
    .gitkeep
  plans/
    .gitkeep
```

The same command writes these framework files in `${aiDir}/`:
- `anti-patterns.md` ← from `framework-files/anti-patterns.md`
- `pre-flight.md` ← from `framework-files/pre-flight.md`
- `work-isolation.md` ← from `framework-files/work-isolation.md` (the procedure the isolation hooks' block messages cite; the always-loaded rule of the same name is only its contract)
- `auto-memory-style.md` ← from `framework-files/auto-memory-style.md` (the user-level auto-memory style guide, read before an auto-memory write)

It renders each document: it replaces each `${aiDir}` with the configured value and turns `$${aiDir}` into a literal `${aiDir}`; never substitute by hand. Nothing else is copied: the hooks and their lib run from the plugin and resolve `aiDir` at runtime.

### Step 4.5: Announce `${aiDir}` binding to project context

So other myspec skills can resolve `${aiDir}/...` paths in their instructions, write the binding to the project's always-loaded agent context. Determine the target file:

- If `AGENTS.md` exists at project root: target it.
- Else if `CLAUDE.md` exists at project root: target it.
- Else: create `AGENTS.md` at project root.

Append (or replace, if a marker section already exists) the following block to the target file. Use the markers exactly — they make the block idempotent on re-runs and on subsequent `update` runs.

```markdown
<!-- BEGIN myspec:paths -->
## myspec paths

Skill instructions reference `${aiDir}/`. Resolve to **`{aiDir from step 2}/`** (configured in `.myspec.json`).
<!-- END myspec:paths -->
```

If the markers already exist in the file, replace everything between them. Do not modify content outside the markers.

### Step 5: Set Up the Harness Config (if user said yes)

Do not copy anything from the plugin's `hooks/` or `lib/`, and do not write a `hooks` key into `.claude/settings.json`: since 3.0 the plugin's `hooks.json` runs the framework hooks, and a settings entry would run a copy a second time (`/myspec:doctor` reports one as `hook-wired-locally`).

Append `.claude/state/` and `.claude/worktrees/` to `.gitignore` (create the file if absent), each when no line covers it yet. The hooks keep per-checkout state in `.claude/state/` (session logs, isolation decisions, the memory ID registry — committing it would make one clone's claims another clone's stale floor), and the field metrics in `.claude/state/metrics/` are not recorded until the line exists. Worktree mode puts linked worktrees in `.claude/worktrees/`, and without the line the main checkout lists them as untracked.

Write every unconditional `rules` entry in `framework-files/manifest.json` (each entry without `when`) to its `dest` with `node "${CLAUDE_PLUGIN_ROOT}/lib/aidir-render.mjs" install rules` from the project root. It renders them as Step 4 does and keeps an existing file. An entry with `when` (today `visual-questions.md`, while `visualQuestions` is `"auto"`) is not copied here: its setting is unset, so its condition is at the default, and the Step 6 blueprint installs it when the user turns it on.

Create `.claude/verification.json` using `templates/verification.json` as the base, substituting verification commands from Step 2 question 4. Leave out each check whose command was left empty: the stop gate counts a required check with an empty command as passed without running anything, and the doctor reports it as `verification-empty`. With no command at all, write `"checks": []`.

If commands were left empty, note, with one line for each check left out: "Add the Lint check to `.claude/verification.json` as `{"name": "Lint", "command": "<your lint command>", "required": true}`. Until then the stop gate does not run it."

Then run each supplied command once. Any that already fails on a clean tree is measuring pre-existing debt, and as a gate it blocks every stop over failures no session caused. For those, tell the user which command failed and offer to fill in its `diffCommand` — the variant the gate runs instead, scoped to `$MYSPEC_BASE_REF` (the merge base with the default branch, exported by the stop hook) and guarded against an empty file set. Leave `command` as the full-repo run.

### Step 6: Offer Blueprint Runs

Ask:
"Would you like to set up project files now? I can guide you through any of these:

1. **Backbone** — project topology file for agent orientation (`setup` with blueprint `backbone`) ← recommended first
2. **CLAUDE.md** — project context file for Claude (`setup` with blueprint `claude-md`)
3. **Conventions** — coding standards and testing patterns (`setup` with blueprint `conventions`)
4. **INDEX.md** — documentation navigation index (`setup` with blueprint `index-md`)
5. **Workflow** — development workflow definition (`setup` with blueprint `workflow`)
6. **Pre-flight** — project-specific pre-flight checks (`setup` with blueprint `pre-flight`)
7. **Anti-patterns** — project-specific anti-patterns (`setup` with blueprint `anti-patterns`)
8. **Visual questions** — layout, UI-state and design questions shown in the browser instead of ASCII; uses more tokens (`setup` with blueprint `visual-questions`)
9. **Skip** — do it manually later with the `setup` skill

Which would you like? Enter numbers separated by commas, `all`, or `skip`."

For each selected blueprint, invoke the `setup` skill with that blueprint name in order.

### Step 6.5: Commit the Setup

The setup files are the ones this run wrote: `.myspec.json`, `${aiDir}/`, `.gitignore`, the `AGENTS.md` or `CLAUDE.md` binding, and, with the harness config, `.claude/rules/` and `.claude/verification.json`, plus the topology file when Step 6 wrote one. Left uncommitted, they get in the way of every later commit question. Run `"${CLAUDE_PLUGIN_ROOT}/lib/git-state.sh"` once for HEAD and the default branch, then:

- **The session answered `develop` at the isolation prompt, or HEAD is detached, the default branch, the topology file's `branches.integration`, or an `isolation.protectedBranches` branch:** commit nothing. List the files and say that `/myspec:feature-implement` Step 0 commits them as `chore: set up myspec`, the first commit on the first feature's branch, whichever flow the user then picks: an untracked `.myspec.json` sends Step 0 down [Develop mode](../_shared/git-helpers.md#develop-mode).
- **Any other branch:** call `AskUserQuestion`, question "Commit the myspec setup on {HEAD}?", header "Commit setup", options "Commit (Recommended)" and "Leave uncommitted". On Commit, stage exactly the setup files (never `git add -A`) and commit with `chore: set up myspec`. Leave out a tracked `.gitignore`, `AGENTS.md` or `CLAUDE.md` whose diff holds edits init did not make, and say so.
- Write and commit the files in the checkout this run started in. Never copy them into another worktree: the originals stay behind in the main checkout and block a later merge.

### Step 7: Print Summary

```
✅ myspec initialized

Project: {name}
AI dir:  {aiDir}/
Hooks:   run from the plugin (nothing copied)
Harness config: {written / skipped}

Created:
  .myspec.json
  ${aiDir}/ (features, memory, ideas, templates)
  {if harness config: .claude/rules/ (every unconditional manifest `rules` entry), .claude/verification.json, .gitignore lines for .claude/state/ and .claude/worktrees/}
Setup:   {committed as `chore: set up myspec` on {HEAD} / left uncommitted for /myspec:feature-implement Step 0}

Next steps:
  1. Run the `bootstrap` skill to verify the setup
  2. Add your first feature with the `feature-spec` skill
  3. Or process an existing idea with the `idea-process` skill
```

## Rules

- Ask one question at a time — do not batch questions. The one exception is Step 2 question 4: its three verification commands are one topic, so they go in one message
- Default to `.ai` for aiDir if user is uncertain; never store a trailing slash
- Skip empty verification commands gracefully (leave the check out, note it needs adding)
- Never overwrite existing `.myspec.json` without explicit confirmation
- Never write to `.claude/settings.json`, `.claude/hooks/` or `.claude/lib/`: the plugin runs the framework hooks and lib itself
- The plugin ships no subagent definitions. Never write to `~/.{harness}/agents/` or to project-scope `.claude/agents/`, `.cursor/agents/`, `.codex/agents/`.

## Verification Checklist

- [ ] `.myspec.json` created with project name, techStack, aiDir (no `project.description`: schema v2 dropped it, nothing read it)
- [ ] `.myspec.json` `frameworkVersion` matches `manifest.json`'s (no hardcoded literal), `migrations` copied from the manifest, no `frameworkFiles` block, `aiDir` without a trailing slash
- [ ] `${aiDir}/features/index.yaml` created
- [ ] `${aiDir}/memory/` directory structure created with all 3 type indexes
- [ ] `${aiDir}/memory/sessions/archive/` created (no `active/` — live logs live in `.claude/state/sessions/`)
- [ ] `${aiDir}/ideas/` directory with instructions files and `processed/`
- [ ] `${aiDir}/anti-patterns.md` created (framework anti-pattern index — distinct from `${aiDir}/memory/index.md`, the Layer 1 memory index)
- [ ] `${aiDir}/pre-flight.md` and `${aiDir}/work-isolation.md` created
- [ ] `${aiDir}` binding written to `AGENTS.md` (or `CLAUDE.md`) between `myspec:paths` markers
- [ ] If harness config enabled: `.claude/rules/` has every unconditional `rules` entry in `framework-files/manifest.json` and `.claude/verification.json` exists; `.gitignore` has `.claude/state/` and `.claude/worktrees/` lines
- [ ] Nothing written under `.claude/hooks/`, `.claude/lib/` or `.claude/settings.json`
- [ ] Step 6.5: the setup files are committed as `chore: set up myspec` on a branch that is not protected, or, in develop mode or on a protected HEAD, listed as left for `/myspec:feature-implement` Step 0
