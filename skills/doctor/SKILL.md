---
name: doctor
description: "Use when the project's myspec setup needs a health check: CLAUDE.md, rules, skills, ${aiDir} docs, memory, manifest. Keywords: setup broken, context bloat. Do NOT use for code (/code-review), one skill (skill-verify) or one feature (feature-verify)."
tags: [audit, maintenance, hooks, context-budget, drift]
---

# Doctor

Health check over every surface that shapes agent behavior in the project. Finds broken wiring, forked framework files, invalid rules, stale anchors, contradictions, dead config, and token bloat; then, with user approval, applies fixes as grouped PRs.

Scope is the *setup*: the framework install and the context, rules, skills, hooks, and indexes an agent reads. It is not a check of the project's own code, features, or specs — the `Do NOT use for` routes in the description own those.

Runs without configuration. An optional per-repo extension file `.claude/rules/doctor.md` (format below) adds project-specific anchors, read-only files, and extra checks.

## Three tiers — pick the cheapest one that answers the question

| Tier | Invocation | Cost | Answers |
|---|---|---|---|
| 0 | `node "${CLAUDE_PLUGIN_ROOT}/lib/setup-doctor.mjs"` | ~1s, no model | Is anything mechanically broken or drifted? |
| 1 | `/myspec:doctor <surface>` | this conversation, no subagent | Is surface X coherent? |
| 2 | `/myspec:doctor` | six subagents + PRs | Full pass over everything |

Tier 0 is not an optional preliminary — it is where every mechanical fact comes from, and
tiers 1 and 2 both start by running it (Phase 0). Reach for tier 2 when the whole setup is
due for a pass; reach for tier 1 when the user named a surface or tier 0 pointed at one.

## Constraints

- **Verify before reporting, re-verify before fixing.** Every finding carries a command-produced evidence line (ls / grep / measured tokens / executed hook). A subagent's finding is a lead, not a fact — the controller re-checks every finding acted on with its own command. Token counts = `wc -c` / 4.
- **No edits before the user approves the Phase 3 report.**
- **Never touch gitignored personal files** (`.claude/settings.local.json`) or anything listed under the extension's `## Read-only` — report findings there as recommendations only.
- **The doctor owns mechanical truth.** File-content drift against the plugin, hook registration and executability, `bash -n`, schema validity of `.myspec.json` / `.claude/verification.json` / `${aiDir}/features/index.yaml`, always-loaded token budgets, dead path and skill references: `setup-doctor.mjs` decides all of these, and its Phase 0 output is handed to every surface audit as given. A subagent that re-derives one of them is spending a model on a `diff` and will disagree with the script sooner or later. Judgment — duplication, contradiction, a claim that disagrees with the code, a description that will not trigger — is what the subagents are for.
- **Severity follows false-positive rate.** Report a finding as blocking only when it is deterministic and has no plausible innocent reading. Everything a project might be doing on purpose is a recommendation. The doctor already grades its own findings this way; match it.
- **Delegate, don't duplicate.** Deep single-skill rework → `/myspec:skill-verify`. Single-feature health → `/myspec:feature-verify`. Session archiving → `/myspec:session-clean`. User-level auto-memory grooming → `/myspec:memory-sanitize`. This skill finds and routes; those skills own the deep passes.

## Workflow

### Phase 0 — Load configuration

1. Read `.myspec.json` for `aiDir` — the key is required since 2.0; when it is absent the tooling uses `.ai` and the setup doctor reports it. Use it everywhere `${aiDir}` appears below.
2. Read the project extension if present — `.claude/rules/doctor.md`. Take its `## Project anchors`, `## Read-only`, and `## Extra checks` sections. Not present → note "no project extension; auditing framework surfaces only."
3. Detect the default branch: the `default:` line of `"${CLAUDE_PLUGIN_ROOT}/lib/git-state.sh"` ([`_shared/git-helpers.md`](../_shared/git-helpers.md)).
4. Run the deterministic checks and keep the result — it is the ground truth every later phase quotes:

   ```bash
   node "${CLAUDE_PLUGIN_ROOT}/lib/setup-doctor.mjs" --json --plugin-root "${CLAUDE_PLUGIN_ROOT}"
   ```

   Each record is `{ id, group, path, detail, remediation: { commands, text } }`. Group them by
   `group` and carry them forward: `install` and `wiring` records go into surface E's brief,
   `schema` and `worktree` into E, `features` into F, `budget` and `refs` into A. The `settings` array is the
   effective project policy, `{ key, value, source, loosens }` for every setting that differs
   from its default; it goes into E's brief and, as given, into the Phase 3 report. The brief says *these are established
   facts, verified by command — do not re-check them, and do not report a finding that
   contradicts one*. A `NOTE` about an unresolved plugin root means the `install` group did not
   run; say so in Phase 3 rather than filling the gap by hand.

   Missing script (the plugin install is incomplete) → note "tier 0 unavailable — update or reinstall the myspec plugin" and
   run the surfaces the old way, accepting that they will be slower and less reproducible.
5. Field metrics, only when `.claude/state/metrics/runs.jsonl` exists in the main checkout (the `SessionEnd` hook records it; absent → skip without comment):

   ```bash
   node "${CLAUDE_PLUGIN_ROOT}/lib/friction-scan/stats.mjs" --json
   ```

   Hand its `hook_blocks` to surface E and its per-skill `blocked_rate`, `fix_rounds` and `hook_blocks` to surface B. They are leads, not findings: a signature blocking in most sessions earns a behavioral re-run of that hook, and a project skill with repeated BLOCKED runs or fix rounds earns a closer read. A `myspec:*` skill that stands out is framework-side: name it in Phase 3 for an upstream issue instead of auditing it here. Field data never makes a finding blocking on its own.

### Phase 1 — Audit the surfaces

**Addressability.** Invoked with an argument (`A`, `hooks`, `skills`, `memory`, …), run only
the matching surface, yourself, in this conversation: work its checklist below plus the
`## Extra checks` items tagged for it, with the Phase 0 records as given, read-only, and record each finding with the command that produced
it. Then go to Phase 2. Dispatch no subagent for one surface: nothing runs beside it, and
Phase 2 re-checks every finding with your own command anyway, so a dispatch adds a handoff
and a second pass and buys nothing. A user who has been pointed at one surface should not
pay for the other five either.

Invoked with no argument, dispatch six parallel read-only agents (Agent tool, general-purpose), one per surface: six fresh contexts running at once is what the fan-out buys. Each brief: the surface's checklist below, plus items from `## Extra checks` tagged for that surface, plus "return structured findings: file, category (invalid | stale-anchor | duplication | contradiction | over-budget | dead | meaningless | restructure), one-line evidence, one-line recommendation, token saving; per-file token table; at most 30 findings, worst first, plus the count cut; raw data, no prose". Forbid edits.

**A. Always-loaded context** — `CLAUDE.md` (repo + parent dir), every `.claude/rules/*.md`.
Tier 0 has already measured the budgets (`over-budget`) and resolved every path and
`/myspec:*` reference and the `topologyFile` pointer (`dead-path-ref`, `dead-skill-ref`, `topology-missing`); those records are in the brief. What
is left is judgment:
- Duplication across files and against `${aiDir}/pre-flight.md` / `${aiDir}/memory/index.md`; contradictions (session lifecycle, routing, vocabularies)
- Rules with no actionable content (things any agent does anyway); sections compressible to a line or table
- For each `over-budget` record, *what* to cut: which sections are compressible, and which are relevant only to a specific activity and should carry `paths:` frontmatter gating instead of loading always
- Hooks a rule file *describes* but that are wired to a different event than the prose claims — tier 0 sees registration, not whether the description matches

**B. Skills + agent definitions** — `.claude/skills/*/SKILL.md`, `.claude/agents/*.md` (and `agents/*.md` in a plugin), audited against `.claude/rules/skill-optimization.md` and `.claude/rules/skill-self-test.md`:
- Anchor verification is the core job: every file path, script name (checked against the package manifest that owns it — monorepo sub-packages have their own), CLI flag, tool/MCP server name (must match a really-registered prefix), alias, tag, and table format the body relies on — check against disk, plus everything in `## Project anchors`
- Cross-agent contract coherence: values one agent's output contract emits must be the only values its consumers branch on (no phantom vocabulary); commands an agent is told to run must sit inside its declared tools
- Descriptions: trigger keywords + "Do NOT use for", never a workflow summary; if a skill triggers on a common word, its body must meet the frequent-load budget (< 200 words)
- Flag skills needing deep rework for a follow-up `/myspec:skill-verify` run instead of re-auditing them inline
- Cross-file context checks in [references/cross-file-checks.md](references/cross-file-checks.md), with its sections in the brief: dispatch contracts in Workflow scripts, agent definitions and shared prompts, no-skill baseline eval evidence, compaction state in long-running skills

**C. `${aiDir}` core docs + project topology** — everything under `${aiDir}/` outside `features/`, `memory/`, `ideas/` (README, INDEX, pre-flight, conventions/, key components), plus the topology file named in `.myspec.json` wherever it sits (it is usually at the project root, not under `${aiDir}`, which is why it needs naming here):
- Run the backbone engine first: `node "${CLAUDE_PLUGIN_ROOT}/lib/backbone-audit/audit.mjs"` — it owns declared-vs-disk drift, workspace members and commands the file never learned about, and the git-backed liveness signals. Do not re-derive them. Exit 3 means it could not run at all: no topology file (a finding only when tier 0 reports `topology-missing`, i.e. `.myspec.json` names one), or a YAML construct it refuses to guess at, which is itself the finding. Read its NOT CHECKED block before characterising the result — a check that did not run is not a clean one. Add only what the script doesn't cover: the prose claims in `/myspec:backbone-sync` step 4
- Spot-check 3–5 load-bearing claims per doc against code: lint flags, ports, directory locations, "not implemented" / "do not do X" claims, architecture framing
- Dead links; docs for tools that left the repo; index files whose `updated:` predates the content they index; advertised-but-empty directories
- Naming: `.md` files under `${aiDir}` in SCREAMING_CASE or PascalCase, `README.md` and `INDEX.md` excepted — `d="${aiDir%/}"; find "$d" \( -path "$d/features" -o -path "$d/memory" -o -path "$d/ideas" \) -prune -o -name '*.md' -print | grep -E '/[A-Z][^/]*\.md$' | grep -vE '/(README|INDEX)\.md$'`. The fix is `git mv` to kebab-case plus every inbound reference
- Duplication clusters — if a fact is stated in 3+ docs, give it one home + cross-refs

**D. Memory tree** — `${aiDir}/memory/` against `.claude/rules/memory-system.md` (triggers, session lifecycle), the layer budgets in `/myspec:memory-create`, the 30-day consolidation in `/myspec:memory-optimize`, and `${aiDir}/auto-memory-style.md`:
- Layer-1 index at its ~200-token budget; entry anchors still match their targets (the memory doctor's `anchor-*` warnings); episodic entries > 30 days old with `persistent: false` and never consolidated; entries over the length caps; ID collisions across namespaces; `.claude/state/sessions/` empty of terminal-status files; user-level auto-memory `MEMORY.md` overlap with project memory

**E. Hooks + harness config** — `.claude/settings.json`, the project's own hook scripts, the framework hooks the plugin runs from `${CLAUDE_PLUGIN_ROOT}/hooks/` (nothing of them is copied into the project since 3.0), `.claude/verification.json`, `.myspec.json`. Tier 0 owns existence, registration, executability, `bash -n`, framework drift, a framework hook still wired or copied locally (`hook-wired-locally`, `hook-copy-retired`), and schema validity; its `install`, `wiring`, and `schema` records are in the brief and are not to be re-derived. This surface is behavior, which no script can settle:
- Execute each hook with synthetic stdin JSON (`printf '{"tool_input":{...},"cwd":"..."}' | CLAUDE_PLUGIN_ROOT="${CLAUDE_PLUGIN_ROOT}" bash <hook>` — the framework hooks find their lib through that variable, as the harness sets it) for both the should-block and the should-pass case, and check the decision against what the hook claims to do. A hook can exist, be wired, be executable, parse cleanly — and still approve everything
- Environment assumptions: commands run where the convention says (host vs container); the worktree case degrades gracefully; a `tooling-absent` record from tier 0 means some gate is currently passing without running
- A required `verification.json` check that runs its work in a container or on another host (`docker exec`, `kubectl exec`, `ssh`), directly or through a script it calls, declares a `cleanup` that stops that work. The Stop hook's cap kills only the local client, so without one every capped stop leaves another run going there
- `verification.json` commands actually exercise this project (right package manager, right workspace) — tier 0 only knows whether a command string is present
- Whether each derived pattern survives its config value, beyond the `aiDir` trailing slash tier 0 catches

**F. Features tree + ideas** — `${aiDir}/features/`, `${aiDir}/ideas/` (structural pass, don't deep-read specs):
- Run the feature-status-audit engine first: `node "${CLAUDE_PLUGIN_ROOT}/lib/feature-status-audit/audit.mjs"` — it owns manifest ↔ disk drift, orphans, status vocabulary, missing docs
- Tier 0 `note-over-cap` / `note-volatile` own manifest `note:` length and PR/SHA state, and `manifest-unknown-key` a near-miss spelling (`notes:`) those checks would skip; the fix replaces the note with one line of current state and moves history to the feature `CHANGELOG.md`
- Add only what the scripts don't cover: notes under the cap that still narrate history; largest-file outliers; index freshness (spot-check 3 mapped paths); ideas queue vs shipped reality

### Phase 2 — Verify and rank

1. Spot-check every subagent finding intended for action with a fresh command (minimum: the top finding per surface). A finding you produced yourself in a single-surface run already carries its command; re-run it only when you edited something since.
2. If a finding does not reproduce, drop it. If a rule and reality disagree (e.g. a mandated spelling that 0-of-N files use), the cheaper, non-breaking side wins — usually fixing the rule.
3. Rank: broken mechanisms > false documentation > contradictions > token waste > restructuring.

### Phase 3 — Report and get approval

Present: per-surface findings with evidence, token table (now → target), the Phase 0 `settings` listing with each `loosens` entry called out, the fix grouping below, the field-metrics lines that led anywhere (when Phase 0 step 5 ran), and a needs-user-decision list. Wait for the user before editing anything. Always needs a user decision: feature status transitions (`/myspec:feature-complete`'s job), orphan-feature promotion, anything in `settings.local.json` or `## Read-only` files.

An upstream issue for a `myspec:*` finding goes to the public myspec repo: describe it against myspec and a fixture, with placeholders (`<app>`, `fix/some-branch`, `TICKET-1`, `<sha>`) for this project's repo, branch, ticket and commit names. GitHub keeps edit history, so scrubbing after posting does not undo a leak; `guard-public-posts.sh` denies a `gh` post that still names them.

### Phase 4 — Apply as grouped PRs

One worktree + branch per group, created from the fresh default branch (`git worktree add .claude/worktrees/<name> -b <branch> origin/<default>`). Standard grouping — if a group has fewer than 3 findings, merge it into a neighbor:

1. `fix/` broken contracts in skills/agents (highest urgency, zero judgment)
2. `fix/` hook repairs — every hook fix ships with a before/after behavioral test in the PR body
3. `docs/` accuracy — false claims, dead refs, deletions, merges
4. `docs/` context diet — always-loaded compression (separate PR so token cuts are reviewable apart from semantic changes)
5. `chore/` corpus — mechanical volume (status normalization, frontmatter, memory compression, manifest bloat); high-volume mechanical edits may be drafted by a subagent against an exact work order, but the controller diff-reviews before committing

Per PR: scan the staged diff for absolute paths (`git diff --cached | grep -nE '/(Users|home)/'` — the same rule `no-absolute-paths.sh` enforces on writes); PR body lists defect → effect → fix with evidence and cross-links the sibling PRs.

## Known bug classes

The regression greps that recur, with the owner that already decides each (a tier 0 finding, an engine, or judgment on a surface): [known-bug-classes.md](references/known-bug-classes.md). Read it before dispatching Phase 1; a row owned by a script is not a subagent's job.

## Project extension format

`.claude/rules/doctor.md`, hand-authored, all sections optional. Section headings are the contract — keep the exact names:

```markdown
## Project anchors
Repo-specific facts surface B must verify (one per line, with the authoritative source).
- Playwright project names: defined in e2e/tests/utils/projects.ts
- e2e/ has its own package.json — check yarn scripts there, not at root

## Read-only
Files the audit may flag but never edit.
- ${aiDir}/invariants.md

## Extra checks
Additional per-surface checklist items, tagged [A]–[F].
- [E] hooks must run inside the dev container, not the host
```

## Verification Checklist

- [ ] Tier 0 run in Phase 0 and its records handed to the surfaces; no surface finding contradicts or re-derives one
- [ ] A single-surface run audited that surface in this conversation, with no subagent
- [ ] Every reported finding carries command evidence; every applied fix was re-verified by the controller, not just the subagent
- [ ] Edited hooks: `bash -n` passes AND a behavioral stdin test was run for the block and pass cases
- [ ] Edited YAML: parsed with `python3 -c "import yaml; yaml.safe_load(open('<file>'))"`
- [ ] Edited `${aiDir}` markdown: frontmatter starts at line 1 with an identity field and a temporal field (`updated`/`created`/`started`/`date` — the validate-frontmatter hook enforces both)
- [ ] Token counts measured before/after (`wc -c` / 4) and stated in each diet PR
- [ ] `git status` clean on the main checkout; every group pushed with an open PR cross-linking the others
- [ ] `## Read-only` files and `settings.local.json` untouched

## Integration

**Routes to** [OPTIONAL]: `/myspec:skill-verify` — deep audit of a flagged skill. `/myspec:feature-verify` — deep audit of a flagged feature. `/myspec:session-clean` — dangling session files found in surface D. `/myspec:memory-sanitize` — user-level auto-memory findings.
**See also:** `/myspec:feature-status-audit` — surface F runs its engine; invoke it standalone for a manifest-only check. `/myspec:backbone-sync` — surface C runs its engine; invoke it standalone to fix topology drift. `node "${CLAUDE_PLUGIN_ROOT}/lib/setup-doctor.mjs"` — tier 0 standalone; `bootstrap` reports its summary every session and `update` verifies itself with it.
