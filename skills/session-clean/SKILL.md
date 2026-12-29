---
name: session-clean
description: "Sweep dangling session files: live logs nobody is still working on, and orphaned files in the session archive."
disable-model-invocation: true
---

# Session Clean

Sweep abandoned session files in `.claude/state/sessions/` (live logs — gitignored, primary checkout), plus orphaned (untracked) files in `${aiDir}/memory/sessions/archive/`. Empty / no-value sessions are deleted; substantive active sessions are archived; substantive live logs whose `status:` is already terminal are archived as-is (finished but never moved); substantive archived sessions are left alone.

**Announce at start:** "Running session cleanup audit."

**Hard rules** (apply throughout):
- Never delete a substantive *active* session — archive instead. Content is signal even if abandoned.
- Never touch a file with `mtime` < 1h without explicit confirmation — a live agent may not have logged yet.
- Never touch a **tracked** file under `archive/` — pruning committed history is out of scope. Untracked files in `archive/` are in scope but require per-file confirmation.
- Never delete a substantive orphaned archive file without explicit confirmation — content has value even if uncommitted.
- Never act on a session whose `worktree:` marker matches a live worktree without per-file confirmation.

## Workflow

### Step 1: Inventory

Resolve both directories first, so a run from a linked worktree sees the main checkout's files:

```bash
SESSIONS=$("${CLAUDE_PLUGIN_ROOT}/lib/session-event.sh" dir)   # live logs
MAIN=$("${CLAUDE_PLUGIN_ROOT}/lib/main-checkout.sh")           # archives go under "$MAIN/${aiDir}"
```

`main-checkout.sh` exit 3 (bare clone or separate git dir: no main checkout): `MAIN` is this checkout. Exit 1: stop and show its stderr.

List `"$SESSIONS"/*.md` and `"$MAIN/${aiDir}"/memory/sessions/archive/*.md`. For each file capture: `session_id` (from filename and frontmatter), `mtime`, location (`active` | `archive`), for archive files the tracked-by-git flag (`git -C "$MAIN" ls-files --error-unmatch <path>` exits 0 if tracked; live logs are never tracked — the state directory is gitignored), frontmatter fields (`status`, `worktree`, `auto_created`, `topic`, `feature`, `started`), and the `## Files touched` list.

**Drop from consideration immediately**:
- Tracked files under `archive/` (committed history — out of scope).
- Your own session: the live log whose `## Files touched` lists a path you edited this session. The harness never exposes the session id to the model; if no file lists your edits, treat the most recently mtime-bumped live log as potentially yours and route it to ambiguous in Step 3.

**State files.** `"$SESSIONS"/*.tsv` (and `*.jsonl`, the deprecated format) are hook state (the stop gate's write ledger, isolation decisions, the feature-implement marker), not logs: never classify or archive one. Those with `mtime` more than 24h ago go in the audit table as one DELETE row and are removed with `rm` on confirmation, each with its `<id>.blobs/` and `<id>.bash/` directories when they exist (the stop gate's file snapshots under a read-only object store, and the Bash status captures); a younger one may belong to a session that is still running, and deleting it loses that session's record of what it wrote. `bash-calls.log` (and `.old`) is the sessions' shared Bash call log, not one session's file: leave it, it rotates itself.

### Step 2: Classify Content

For each file, parse the body. A session is **empty / no value** if it contains only template scaffolding or auto-generated boilerplate with no human or agent insight added:

- **Empty / no value** — any of these patterns:
  - Zero data rows in the `## Log` table (only header + separator), `## Insights` blank, all `## Outcome` bullets blank (`**What worked**:` etc. have no text after the colon).
  - `## Log` contains only auto-generated boilerplate entries (e.g., `session started`, `auto-created`, generic status pings) AND `## Insights` is blank AND `## Outcome` bullets are blank. A row counts as boilerplate if its content adds no recoverable information beyond what the frontmatter already encodes.
- **Substantive**: anything else — at least one log row with real content, or any text under `## Insights`, or any populated `## Outcome` bullet.

When in doubt between boilerplate and substantive, treat as substantive (safer side).

### Step 3: Liveness Gate

A file is **safe to act on** only if ALL hold:

- The newest `mtime` among the session's files (`<id>.md`, `<id>.tsv`, `<id>.jsonl`, `<id>.bash/`) is more than 6 hours ago (`date +%s` minus it > 21600); a working session can leave its log untouched for hours. The 1–6h band is ambiguous, below
- `worktree:` from frontmatter does **not** match a **non-main entry** of `git worktree list --porcelain` (compare `worktree:` against entry basenames; the main checkout is always listed but considered shared — for sessions without a worktree marker, use mtime alone). Field missing also passes.
- For live logs: `status:` is `active`, or a terminal status (`completed` | `abandoned`) — a terminal live log is finished but was never moved, and is misplaced rather than dangling (defensive: skip any other value). For untracked files in `archive/`: `status:` is a terminal status or missing; `status: active` inside `archive/` is anomalous, route to ambiguous.

If `mtime` is 1–6h old OR the worktree marker matches a live worktree but no commits in last 1h → **ambiguous**.

### Step 4: Decide Action

| Location | Classification | Liveness | Action |
|---|---|---|---|
| `active/` | Empty / no value (any `status:`) | safe | DELETE (`rm`) |
| `active/` | Substantive, `status: active` | safe | ARCHIVE (`session-log.sh abandon` sets `status: abandoned`, then `mv` to `archive/YYYY-MM-DD-{slug}.md`; per Step 6) |
| `active/` | Substantive, `status:` already terminal | safe | ARCHIVE (misplaced, not dangling — `mv` to `archive/YYYY-MM-DD-{slug}.md`; keep the existing `status:`; staging per Step 6) |
| `active/` | Empty or Substantive | ambiguous | ASK per file |
| `archive/` (untracked, orphaned) | Empty / no value | safe | ASK per file — recommend DELETE (`rm`); orphan with no value and no git history to preserve |
| `archive/` (untracked, orphaned) | Substantive | safe | SKIP — already in archive, content has value, leave for the user to commit |
| `archive/` (untracked, orphaned) | any | ambiguous | ASK per file |
| Any | any | live (mtime <1h or live worktree+recent) | SKIP |

### Step 5: Report

Print a table before any mutation:

```
## Session Cleanup Audit

| # | session_id (short) | loc | tracked | topic | classification | mtime | action | reason |
|---|---|---|---|---|---|---|---|---|
| 1 | 40b2f520 | active | no | auto:mockups | empty | 1d ago | DELETE | no log/insights/outcome |
| 2 | f73e26d3 | active | no | auto:calibration | substantive | 2d ago | ARCHIVE | 3 log rows |
| 3 | abc12345 | active | no | bugfix-x | empty | 30m ago | SKIP | mtime <1h (likely live) |
| 4 | 9981ee07 | archive | no (orphan) | auto:scratch | empty | 3d ago | ASK→DELETE | orphaned untracked, only boilerplate log |
| 5 | 5512aa11 | archive | no (orphan) | refactor-auth | substantive | 5d ago | SKIP | orphaned but has content; leave for user to commit |

Summary: 1 to delete, 1 to archive, 1 orphan-delete (after ask), 2 skipped, 0 ambiguous
```

### Step 6: Confirm and Execute

Ask: "Proceed? (yes / no / selective)"

- **yes**: execute all recommended actions; orphan-deletes in `archive/` still require per-file confirmation
- **no**: exit
- **selective**: prompt per row

For ambiguous rows, ask per file: `delete / archive / skip`.
For orphaned `archive/` rows marked ASK→DELETE, ask per file: `delete / skip`.

For ARCHIVE of a live log whose `status:` is already terminal: leave `status:` alone (it finished properly; only its location is wrong), then `mv` as below.
For ARCHIVE: set `status: abandoned` (the session was swept, not completed — `/myspec:session-complete` owns `completed`) with `"${CLAUDE_PLUGIN_ROOT}/lib/session-log.sh" abandon <log>`, `<log>` being the live log's full path, while it is still in `$SESSIONS`. Never Edit or Write the log or the archive: Claude Code refuses both in the main checkout while the session is in a worktree it entered. Exit 1 changed nothing: show its stderr and skip the row. Then `mv` to `"$MAIN/${aiDir}"/memory/sessions/archive/YYYY-MM-DD-{slug}.md`, never into a linked worktree, where `git worktree remove` would delete it. Leave it unstaged (the user commits it); only when `main-checkout.sh` exited 3 in Step 1, where it sits in this checkout, `git add` it and tell the user it survives `git worktree remove` only once committed. Slug: kebab-case of `topic`; if topic is empty or still `auto:*`, use `orphaned-{first 8 of session_id}`. Date: from `started:` if parseable, else today.
For DELETE of a live log: `rm`.
For DELETE in `archive/` (orphan): `rm` only — never run `git rm` here (in-scope archive files are always untracked by construction).

Print one-line summary on completion.

## Verification Checklist

- [ ] Listed all `"$SESSIONS"/*.md` and `"$MAIN/${aiDir}"/memory/sessions/archive/*.md` files, both resolved by the helpers above
- [ ] Filtered out tracked files in `archive/`
- [ ] Skipped current agent's own session (matched by `## Files touched`, or marked ambiguous)
- [ ] Each file classified empty/no-value or substantive (boilerplate-only logs counted as empty)
- [ ] Liveness gate applied (mtime > 6h safe / 1–6h ambiguous, worktree marker not in `git worktree list`, status check)
- [ ] Audit table printed before any mutation (with `loc` and `tracked` columns)
- [ ] User confirmed before any delete/archive
- [ ] Orphaned archive deletes confirmed per file
- [ ] Substantive active sessions archived to `archive/YYYY-MM-DD-{slug}.md` with `status: abandoned` set by `session-log.sh abandon`, never Edit or Write
- [ ] Substantive terminal-status live logs archived with their existing `status:` preserved
- [ ] Empty live logs removed (`rm`)
- [ ] `.tsv` and `.jsonl` state files older than 24h (and their `.blobs/` and `.bash/` directories) listed as one row and removed on confirmation; none classified or archived
- [ ] Empty orphaned archive sessions removed (`rm` only)
- [ ] No tracked file under `archive/` was touched
- [ ] Final one-line summary printed
