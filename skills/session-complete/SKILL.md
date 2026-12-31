---
name: "session-complete"
description: "Use when a tracked session is finished and ready to archive. Keywords: wrap up, end session, extract memories. Your own session only. Do NOT use mid-implementation or on another agent's file (session-clean)."
---

# Session Complete

## Prerequisites

Requires at least one live log in `SESSIONS`, the main checkout's gitignored `.claude/state/sessions/` (a git common dir's `myspec-state/sessions/` when there is no main checkout). Resolve it from wherever you are, a linked worktree included:

```bash
SESSIONS=$("${CLAUDE_PLUGIN_ROOT}/lib/session-event.sh" dir)
```

## Workflow

### 1. Identify Target Session

List `"$SESSIONS"/*.md`.

- **Zero files**: Abort. Tell user: "No active sessions found. Either no code was edited this session (the hook only auto-creates on code edits) or all sessions were already archived. Use `/myspec:session-start` to create one manually."
- **Exactly one file**: Use it.
- **Multiple files**: Yours is the one whose `## Files touched` lists a path you edited this session — the harness never exposes the session id, but the paths are known to you. If none or several match, fall back to the latest mtime, show the user every active file (`session_id` prefix + topic + started + age) and confirm before proceeding. Multiple-active is normal when several top-level sessions share a checkout.

Subagents share their parent's session id, so their edits land in the parent's file, tagged `(subagent <agent_id>[, <agent_type>])`. An untagged line is the main session's own edit. A tagged line is delegated work: it makes the file yours only if that agent id is one your Agent tool reported, and in the Outcome it is credited to that subagent, not to you. A subagent never completes the session it ran in; it reports back to its controller.

Set `TARGET_FILE` to the chosen file path. Do NOT touch sibling active files.

### 2. Update Session Log

**Evidence before claims.** `completed` means verified, not finished typing. The Stop hook (`verify-before-stop.sh`) runs the project's configured checks mechanically; this table covers what it cannot:

| Claim | Requires | Not sufficient |
|-------|----------|----------------|
| Bug fixed | The original symptom reproduced, then passes | Code changed, assumed fixed |
| Requirements met | Line-by-line spec checklist verified | Tests passing |
| Subagent task completed | `git diff` shows the expected change | The agent reported "success" |

Never write "should work" or "probably passes" into the Outcome. Run the command, read the output, then record the result.

1. Write the Outcome text, without its `## Outcome` heading, to a file in the session scratchpad or another temp directory:
   - What worked (the successful solution)
   - What was the root cause of the issue (if applicable)
   - Key insights discovered
2. Complete the log. Give a real topic in place of an `auto:` one, else repeat the log's own:

   ```bash
   "${CLAUDE_PLUGIN_ROOT}/lib/session-log.sh" complete <TARGET_FILE> <outcome-file> --topic "<topic>" [--feature <name>]
   ```

   It sets `status: completed`, the topic and the feature, and replaces the Outcome section. Never Edit or Write `TARGET_FILE`: Claude Code refuses both in the main checkout while the session is in a worktree it entered. On exit 1 it changed nothing: fix what its stderr names and run it again.

### 3. Analyze Session for Typed Extractions

Review the log table, paying attention to Type column hints:

- `P` entries with ✅ or ❌ → candidate procedural memories
- `S` entries with 💡 → candidate semantic facts
- Significant decisions or events → candidate episodic memories

Then decide for each candidate whether it should be a check instead of a memory, per [`_shared/check-or-memory.md`](../_shared/check-or-memory.md). For a mistake made in this session, look in the memory indexes for one that already covers it.

### 4. Propose Extractions to User

If no candidates meet the threshold (all trivial, or duplicates of a memory that was not broken in this session), report: "No memories worth extracting from this session." and skip to step 6.

Otherwise, present a numbered list:

```
Session complete. N proposals:

1. [semantic] <one-line fact description>
2. [procedural] <one-line pattern description>
3. [episodic] <one-line event description>
4. [check] <mistake> → <what fails, and in which file or tool>
5. [check] <mistake>, made again although <ID> covers it → <what fails, and in which file or tool>
6. [update <ID>] <mistake>, made again although <ID> covers it, and no script can catch it → <new hook and triggers>

Save all / select (e.g., "1,3") / skip?
```

Filter out:
- Trivial findings (typos, obvious config)
- Things that aren't non-obvious
- Duplicates of existing memories (check indexes first), except a mistake that was made again: that one is a `[check]` line, or an `[update <ID>]` line when no script can catch it

Only "all", a list of numbers, or a yes to the numbers you just recommended approves. A reply that hands the choice back ("you decide", "I don't know", "your call") approves nothing: say which numbers you would save and why, and ask again. If the user hands it back a second time, save none, say so, and go to step 6.

### 5. Create Approved Memories

For each approved `[check]`: print its block from `_shared/check-or-memory.md` and write nothing. Save a memory for it too only when the user asks for both.

For each approved `[update <ID>]`: invoke `/myspec:memory-create` for an UPDATE of that memory with the new `hook` and `triggers`.

For each other approved extraction:
→ Invoke `/myspec:memory-create` (REQUIRED) with `type` parameter (procedural/semantic/episodic)
→ Pass the relevant log entries and context

### 6. Archive Session

Move `TARGET_FILE` to `<main>/${aiDir}/memory/sessions/archive/YYYY-MM-DD-{slug}.md`, where `<main>` is the main checkout, never a linked worktree: `git worktree remove` deletes an ignored or uncommitted archive with the worktree. Resolve it from wherever you are:

```bash
"${CLAUDE_PLUGIN_ROOT}/lib/main-checkout.sh"
```

| Exit | `<main>` |
|------|----------|
| 0 | The path it printed: the main checkout, or the project root without git. Leave the archive unstaged there (the user commits it) |
| 3 (bare clone or separate git dir: no main checkout) | This checkout. `git add` the archive and tell the user it survives `git worktree remove` only once committed |
| 1 | None: stop, show its stderr, and leave `TARGET_FILE` where it is |

Where slug is derived from the (refined) topic — never archive with `auto:` in the slug.

**Slug format**: Use lowercase with hyphens, derived from the topic. Examples:
- "Fix StreetView not updating" → `YYYY-MM-DD-fix-streetview-updating.md`
- "Implement marker clustering" → `YYYY-MM-DD-implement-marker-clustering.md`

If the slug would collide with an existing file in `<main>/${aiDir}/memory/sessions/archive/`, append a short session_id prefix: `YYYY-MM-DD-{slug}-{session_id_first8}.md`.

### 7. Friction Report

Run the transcript scan with every session id the work ran under, comma-separated, the archived log's `session_id` first. A resumed session continues under a new id with its own log, so add the `session_id` of each other log that step 1 matched by your edited paths, and any id the user names. If the archived log has no `session_id` (manual sessions may leave it empty), skip the scan and say "Friction report skipped: the session log has no session_id".

```bash
node "${CLAUDE_PLUGIN_ROOT}/lib/friction-scan/scan.mjs" --session=<session_id>[,<resumed_session_id>...]
```

It reads each session's Claude Code transcript and its subagent transcripts as one run, names on stderr any id it found no transcript for, uses no model tokens, and prints nothing when no pattern crosses a threshold. It never writes files.

| Exit | Do |
|------|----|
| 0, empty output | Say nothing about friction |
| 0, a table | Show the table as printed, with its footer lines. Do not re-attribute rows: `owner` comes from fixed rules (repeats, known hook messages, subagent verdicts), and `unknown` is an answer, not a gap to fill |
| 1 (usage error), 2 (no transcript for any id) or 3 (format not recognized) | One line: "Friction report skipped: <stderr>" |

**Prompts.** Rows that one fix is likely to cover share one prompt. The footer lists the prompts, one per line: `- <key> recommended|optional: <title>, owner <owner> (rows …)`, and the `--until=<time>` that a rerun needs. When it is there, ask one multi-select AskUserQuestion about the prompts, not the rows: one option per prompt in the footer's order (label `<title>, owner <owner>`, with `(Recommended)` when the footer says recommended; description: its rows, their patterns and counts, and for an optional one that there is often nothing to fix) plus `No prompt`, at most 3 prompts per question, further prompts in further questions of the same call (at most 4), each question numbered in its text (`1 of 2`): Claude Code rejects two equal question texts or option labels. `No prompt` keeps a question valid with one prompt: Claude Code rejects a question with fewer than 2 options. Prompts past the 12th: name their keys in one line instead. A prompt picked together with `No prompt` counts as picked. Print all picked prompts with one rerun, with the same ids:

```bash
node "${CLAUDE_PLUGIN_ROOT}/lib/friction-scan/scan.mjs" --session=<same ids> --prompt-key=<key>[,<key>...] --until=<time from the footer>
```

`--until` keeps out what this session wrote after the table. A count can still be a little higher when a subagent was running during the first scan. On a non-zero exit, print one line: "No prompt: <stderr>". With several keys, a line `===== prompt <key> =====` opens each prompt. Print each prompt unchanged, without that line, in its own fenced block whose fence is longer than any backtick run inside it, for the user to paste into a fresh session. Do not start that work here. When a footer line says two picked prompts are about the same file, repeat it after the blocks. The prompt names no issue directory: the session that runs it finds where the project tracks issues.

Owners: `myspec` — framework-side; `setup` — this project's myspec install drifted (a registered hook is missing, fixed by `/myspec:update`) or a command a hook needs is missing on this machine; `harness` — Claude Code itself; `project` — the project's checks, spec or hooks; `unknown` — not attributable from the transcript alone.

Opt out per project with `"feedback": { "frictionReport": false }` in `.myspec.json`, or per shell with `MYSPEC_DISABLE_FRICTION_REPORT=1`.

### 8. Confirm Completion

Report to user:
- Number of memories created (by type)
- Checks the user picked, each still to be built
- Archive location
- Friction rows by owner, if the report printed any

## When NOT to Use

- Work is not finished (still implementing, debugging, or testing)
- Session was abandoned without resolution (leave it `status: active`; once the log is more than 6 hours old, `/myspec:session-clean` archives or deletes it)
- Quick tasks where no session log was created

## Example Outcome Section

```markdown
## Outcome

**What worked**: Destroying and recreating the StreetView instance instead of updating props.

**Root cause**: Google Maps StreetView API caches internal state that persists when props are updated. Only a full teardown (`destroyStreetView()` + `await nextTick()` + `createStreetView()`) resets the cached state.

**Key insights**:
- Updating :key on the component wrapper doesn't destroy the Google Maps instance
- The API's refresh methods don't clear cached coverage dates
- Always verify `streetViewInstance !== null` after recreation
```

## Verification Checklist

- [ ] `TARGET_FILE` no longer exists under `SESSIONS`
- [ ] Sibling active sessions (other agents) were NOT touched
- [ ] Archive file exists at `<main>/${aiDir}/memory/sessions/archive/YYYY-MM-DD-{slug}.md` with `status: completed`, `<main>` being what `main-checkout.sh` printed (`ls` that absolute path; from a linked worktree it is not under the cwd)
- [ ] Outcome section is filled (what worked, root cause, key insights)
- [ ] Approved memories were created via `/myspec:memory-create` (check respective index files)
- [ ] User was presented extraction list; only selections the user approved were saved (none after two hand-backs, and the user was told)
- [ ] Each mistake that a script could catch was proposed as a check with its place, and no check was written
- [ ] Friction scan ran with every session id the work ran under; its table (if any) was shown unedited
- [ ] Each prompt in the footer was offered once, and each picked prompt was printed unchanged
