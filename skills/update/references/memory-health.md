# Memory health (update Step 3.6)

Since v1.23.0 the index tables are generated from the memory files, and `memory-claim-id.sh` refuses to allocate IDs until the doctor passes — so never skip this.

1. Verify the indexes — must print `memory indexes are up to date`:
   ```bash
   node "<plugin lib>/memory-index.mjs" --check
   ```
   `stale` → regenerate with `node "<plugin lib>/memory-index.mjs"`. Refused because a memory lacks `hook:` → run it with `--backfill --dry-run`, show the output (`from heading (review)` means the H1 became the hook — list those for the user to review), apply with `--backfill`, then re-check.
2. Health:
   ```bash
   node "<plugin lib>/memory-doctor.mjs"
   ```
   Report its summary line in Step 6. Remaining errors (duplicate IDs across branches, malformed anchors) are project content: list them, do not fix them silently.
3. Ensure `.gitignore` contains a `.claude/state/` line — the ID registry is per-checkout state and must never be committed. Append it if missing (create `.gitignore` if absent).

If `node` is unavailable, print, with `<plugin lib>` written out as its path: "Memory health check skipped — node not found. Run `node \"<plugin lib>/memory-index.mjs\" --check` when it is available; ID allocation is blocked until the doctor passes."
