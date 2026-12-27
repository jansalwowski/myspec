---
name: "session-start"
description: "Use when starting a non-code session (debugging without edits, discovery, doc-only work). Do NOT use for code-editing work."
---

# Session Start

## When This Skill Applies

Sessions are **auto-created** on first code edit by `mark-code-changed.sh` (PostToolUse hook, Write/Edit and Bash) at `.claude/state/sessions/{session_id}.md` in the primary checkout, gitignored. Manual invocation is only useful for:

- **Discovery work** — exploring unfamiliar code without editing
- **Debugging without code changes** — investigating logs, configs, or running services
- **Doc-only work** that warrants tracking

For ordinary code-editing work, skip this skill — the hook handles it.

## Prerequisites

`/myspec:memory-preflight` or `/myspec:bootstrap` should have run earlier in the session.

## Workflow

### 1. Check for Existing Active Session

Resolve the session directory from wherever you are, a linked worktree included, and list `"$SESSIONS"/*.md`:

```bash
SESSIONS=$("${CLAUDE_PLUGIN_ROOT}/lib/session-event.sh" dir)
```

Your own session is the file whose `## Files touched` lists a path you edited this session; with `auto_created: true` and a recent mtime it is the hook's log for the current agent. Refine it (step 3) instead of creating a new one.

If several exist and none lists your edits — check `started` and the `Context` line to identify the relevant one, and confirm. Multiple-active is normal when several top-level sessions share a checkout. Subagents share their parent's file, and their paths carry a `(subagent <agent_id>)` tag.

### 2. Determine Mode

- `debugging` — Repeated errors, stuck loops, investigating failures
- `discovery` — Exploring unfamiliar code, researching how things work
- `implementation` — Building features, significant refactors

### 3. Create or Refine Session Log

Write the log only through `lib/session-log.sh`, never with Edit or Write: it lives in the main checkout, and Claude Code refuses Edit and Write there while the session is in a worktree it entered. Each command prints the log's path; a bad argument exits 1 and changes nothing. `<log>` is the full path of the log: the one from step 1's listing, or the path `new` printed. Type it out in each call; `$SESSIONS` is gone in a later Bash call.

**Refining an auto-created session**: sets `topic`, `mode`, `feature` (kept when omitted), `auto_created: false`, and replaces the Context body.

```bash
"${CLAUDE_PLUGIN_ROOT}/lib/session-log.sh" refine <log> --topic "<topic>" --mode <mode> [--feature <name>] --context "<goal>"
```

**Creating a new manual session** (no auto-created file exists): `<slug>` is a short hyphenated topic (the harness session_id is not exposed to the agent). It creates `$SESSIONS/<slug>.md` from the project's `${aiDir}/.templates/session-log.md` (a built-in layout when there is none) with `status: active`, `started` now and empty `session_id`, and refuses a slug that exists.

```bash
"${CLAUDE_PLUGIN_ROOT}/lib/session-log.sh" new <slug> --topic "<topic>" --mode <mode> [--feature <name>] --context "<goal>"
```

- `--topic`: Brief description of the work; not `auto:…`
- `--feature`: Feature name; leave out for cross-cutting work
- `--mode`: The mode from step 2
- `--context`: 1-2 sentence goal; no `#` or `##` heading lines

## Session Logging Guidelines

After each significant action, append a row to the log table. The script numbers the row and escapes `|`:

```bash
"${CLAUDE_PLUGIN_ROOT}/lib/session-log.sh" row <log> --action "<action>" --result <✅|❌|💡> --type <P|S|E> [--files "<file:line>"] [--attempt <n>] [--note "<note>"]
```

- **Action**: Brief description (e.g., "Update props", "Add lifecycle hook")
- **File(s)**: File path and line number if applicable
- **Result**: ✅ (success), ❌ (failure), or 💡 (discovery)
- **Attempt**: Increment when repeating same/similar approach (default 1)
- **Type**: Tag each action with the type of knowledge it produces:
  - `P` = procedural (how to do/not do something)
  - `S` = semantic (a fact about the system)
  - `E` = episodic (a significant event or decision)
  This guides multi-type extraction at session-complete.
- **Note**: Optional context, especially for repeated attempts

## Where the Log Lives

Session logs live in `.claude/state/sessions/` of the **main checkout of the repository the edited file belongs to** — one queue per repo, whatever cwd the harness hands the hook. The directory is gitignored and outside the doc tree, so no git or worktree operation needs a special case for it.

| Edit happened in | Log lands in |
|------------------|--------------|
| The primary checkout | That checkout's `.claude/state/sessions/` |
| A linked worktree (`.claude/worktrees/<slug>/`) | The **main** checkout's `.claude/state/sessions/`, not the worktree's |
| Another repository (cross-repo session) | **That** repo's main checkout, if it is a myspec project; otherwise no log |

A log inside a worktree is invisible to the staleness sweep and to `/myspec:session-complete`, and `git worktree remove` destroys it. `## Files touched` records every code path relative to the main checkout, worktree segment included. Bash-driven edits (`sed -i`, redirects, `tee`, `git apply`) create and extend the log too; a script writing from inside a heredoc body is not seen — run it as a file, or use the Write tool.

## Escalation and Risky Changes

Past 2–3 attempts on the same surface, more iteration usually masks a misdiagnosis. The triggers, the pause message, and the commit-first advice for risky changes are in `${aiDir}/pre-flight.md` ("Escalation Triggers", "Before Risky Changes"); the log's Attempt column is what makes them detectable.

## Example Log Entries

```markdown
| # | Action | File(s) | Result | Attempt | Type | Note |
|---|--------|---------|--------|---------|------|------|
| 1 | Update streetview props | StreetViewPanel.vue:42 | ❌ | 1 | P | |
| 2 | Update streetview props | StreetViewPanel.vue:42 | ❌ | 2 | P | Same approach! |
| 3 | Destroy/recreate instance | StreetViewPanel.vue:35-70 | ✅ | 1 | P | Per user hint |
| 4 | Found geocoding uses OpenCage API | geocodeService.ts | 💡 | 1 | S | Not Google as assumed |
```

## Verification Checklist

- [ ] Session file exists at `.claude/state/sessions/{session_id_or_slug}.md`
- [ ] Frontmatter has all required fields populated (topic, mode, started, status)
- [ ] Mode is one of: `debugging`, `discovery`, `implementation`
- [ ] Context section has 1-2 sentence goal
- [ ] Sibling active sessions (other agents' files) were NOT touched
- [ ] The log was written only through `lib/session-log.sh`, never with Edit or Write

## When NOT to Use

- Code-editing work — auto-creation handles this
- Quick fixes without debugging (<3 actions)
- Documentation-only work that's a one-shot edit
