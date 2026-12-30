# `/myspec:feature-complete` — examples

Marks a feature as shipped: syncs `tech-spec.md` to reality, updates the manifest, archives the implementation plan, updates the CHANGELOG, and offers branch integration. Runs after `feature-implement` is done and (ideally) `feature-verify` is green.

**Contents**

- [Clean completion](#clean-completion) — straightforward end-of-feature wrap-up
- [Discovers late drift during completion](#discovers-late-drift-during-completion) — the skill detects mismatch and routes to spec-sync mid-flow

---

## Clean completion

The standard path: implementation finished, verify is green, the user runs complete to flip status and archive.

### Setup

`favorite-reports` finished `feature-implement`. All 6 plan tasks `[x]`. The user ran `/feature-verify favorite-reports` — clean report. Now wrapping up.

### Invocation

```
/myspec:feature-complete favorite-reports
```

### Skill flow

#### Phase 1 — Docs sync

1. **Read current state**: loads `tech-spec.md` (v1, status: draft because it's been waiting on completion), `spec.md` (v1, approved), manifest entry (`status: in-progress, phase: 1`).
2. **Validate Implementation Steps**: the 6-step outline matches what shipped (the plan's checkboxes, now all `[x]`, tracked progress). No changes.
3. **Update File Inventory**: cross-checks planned vs. actual. One file ended up in a different sub-directory than planned (`src/features/reports/favorites/sort.ts` vs. planned `src/features/reports/sort-favorites.ts`). Skill prompts:

   > File Inventory drift:
   >
   > - Planned: `src/features/reports/sort-favorites.ts`
   > - Actual: `src/features/reports/favorites/sort.ts`
   >
   > Update the inventory to match the actual path?

   User confirms; the inventory row is updated.

4. **Document decisions made**: scans the diff for any unrecorded design choices. Finds one — the StarButton uses optimistic UI updates rather than waiting on the API response. Skill prompts:

   > I see the StarButton implementation uses optimistic updates. Should I add an ADR to capture this?

   User: yes. ADR-2 added: *"StarButton uses optimistic UI for star/unstar."* Context: instant feedback on a low-stakes mutation; rollback on API error.

5. **Update frontmatter**: `tech-spec.md` `last_updated: 2026-04-30`. Its `status:` stays `approved`: doc status is the review state (`draft | approved | deprecated`), and "complete" belongs to the manifest in step 6. `based_on_spec_version: 1` already aligned.

6. **Update Feature Manifest**: edits `ai/features/index.yaml`:

   ```yaml
   - name: favorite-reports
     title: "Favorite Reports"
     status: complete       # was in-progress
     phase: 1
     priority: P2
     depends-on: []
   ```

   The in-progress `note: "Tasks 1-4 done; 5-6 pending"` is deleted, not appended to — nothing was deferred, so there is no pointer to keep. Had a task been deferred, the note would be replaced by one line such as `"CSV export deferred; see plans/2026-04-30-favorite-reports.md"`.

7. **Archive implementation plan**: moves `implementation-plan.md` → `plans/2026-04-30-favorite-reports.md`. Adds `archived: 2026-04-30` to its frontmatter.

   Creates `CHANGELOG.md`:

   ```markdown
   # Favorite Reports Changelog

   | Date | Plan | Summary | Status |
   |------|------|---------|--------|
   | 2026-04-30 | [Favorite Reports — Implementation Plan](plans/2026-04-30-favorite-reports.md) | End-to-end favoriting: schema, service, API, hook, UI, sort. | complete |
   ```

8. **Cross-reference check**: `dependencies.md` has no upstream dependencies, no downstream features yet. Nothing to update.

9. **Topology check**: skipped — the feature added no workspace member, package or top-level command, so the topology file cannot have gone stale from it.

10. **Compact tech-spec.md**: nothing to remove. The tech-spec was written from the current template (numbered outline, no checkboxes) and step 3 already fixed the one stale inventory row.

The skill reports:

> Phase 1 complete. Documentation synced. Plan archived.

#### Phase 2 — Verification

`verify-suite.sh` runs the required checks. Each check passed in `feature-implement`'s completion run. Phase 1 changed only files under `${aiDir}/` (the tech-spec, the manifest, the archived plan and the feature's `CHANGELOG.md`), so every check prints `reused` and nothing runs. Had Phase 1 also edited the root `README.md`, a check without `paths` would run again, and a check whose `paths` match none of the changed files would still print `reused`.

#### Phase 2b — Comprehension (optional)

The skill asks once:

> Walk through the change and answer a few questions before merging?
>
> - **Walk me through it**
> - **Skip**

User: Walk me through it.

The skill traces the code paths from the branch diff — `StarButton` (`src/features/reports/StarButton.tsx:14`) → `useReportFavorites` (`src/features/reports/useReportFavorites.ts:22`) → `POST /api/reports/:id/favorite` (`src/api/reports/favorite.ts:9`) → `ReportFavoritesService.add` (`src/features/reports/favorites/service.ts:31`), which writes `report_favorites` — then lists ADR-2 (optimistic update with rollback), added to the tech-spec in Phase 1, and the archived plan's Execution Log (it holds no `Decision`, `Waiver` or `Deferred minor` entries):

> - `Ruling: unique index on (user_id, report_id); a duplicate star returns 200, not 409 — re-clicks are not errors — cost if wrong: a client that relies on 409 to detect a double star never sees it`
> - `Parked (Phase 2): reviewer asked for a transaction around add + count — Ruling: the count is read-only and never written back`

Then three questions in one message:

> 1. A user double-clicks the star. What does the second request return, and why?
> 2. The API call fails after the optimistic update. What does the user see?
> 3. Why is there no transaction around `add` and the favorites count?

The user answers 1 and 3 correctly and leaves 2 blank. The skill confirms 1 and 3 in a line each, and for 2: "The star rolls back and a toast shows the error — `useReportFavorites.ts:48`." It moves on to branch integration; the answers gate nothing.

#### Phase 3 — Branch integration

The skill commits the Phase 1 doc changes (`docs(favorite-reports): complete`), then checks `git status`:

```
On branch feature/favorite-reports
Your branch is ahead of 'origin/main' by 7 commits.
Working tree clean.
```

Asks:

> Branch integration:
>
> - **A) Open a PR** — I'll run `gh pr create` with a generated title + body summarizing the changes.
> - **B) Merge to main** — local merge. Use this if you don't use PRs for this kind of feature.
> - **C) Skip** — I'll leave the branch as-is and you'll handle integration manually.

User: A.

The skill runs:

```bash
gh pr create --title "feat: favorite reports" --body "$(cat <<'EOF'
## Summary
Adds a "favorite reports" capability — users star reports to pin them
to the top of their list.

## Changes
- New `report_favorites` table
- `ReportFavoritesService` with add/remove/list/isFavorite
- `POST /api/reports/:id/favorite` and `DELETE /api/reports/:id/favorite`
- `useReportFavorites` hook
- `StarButton` in ReportListRow (optimistic UI)
- Pin-to-top sort in the list query

## Test plan
- [x] Unit tests pass (service, hook)
- [x] API tests pass (handlers)
- [x] E2E test passes (favorite → unfavorite → list order)
- [ ] Manual: star a report, refresh, confirm pinning persists

🤖 Generated with [Claude Code](https://claude.com/claude-code)
EOF
)"
```

Returns the PR URL.

### Result

- `tech-spec.md` status flipped to `complete`, ADR-2 added, file path corrected.
- Manifest status flipped to `complete`.
- `implementation-plan.md` moved to `plans/2026-04-30-favorite-reports.md`.
- `CHANGELOG.md` created with one row.
- PR opened with auto-generated description.
- The user walked through the change and was pointed to the rollback path they could not explain.

### Why this example matters

- **Completion is mostly bookkeeping, but the bookkeeping matters.** The CHANGELOG entry is what a future agent finds when they run `feature-verify` next year — without it, they have no record of what shipped when.
- **The skill detects undocumented decisions.** Optimistic UI for star/unstar is a small choice but a real one — capturing it as ADR-2 means the next person doesn't ripip out the optimism thinking it was an oversight.
- **File path drift is normal during implementation** and the skill expects it. Reconciling the inventory at completion (rather than fighting drift in real-time) is the right trade-off.
- **The comprehension pass is offered, never forced.** It runs only on "Walk me through it" (never under autopilot or `--pr`), asks about rulings and boundaries rather than names, and answers a blank with a file:line instead of blocking the merge.
- **A local merge from an entered worktree starts with `ExitWorktree`.** Had the session entered its worktree with `EnterWorktree` and the user picked B, the skill calls `ExitWorktree` with `keep`, merges in the main checkout, runs the unit tests there with no prefix, and removes the worktree in step 4.
- **`--pr` answers the integration question in advance.** `/myspec:feature-complete favorite-reports --pr` pushes the branch and opens the PR without asking. On the default branch, a protected branch or uncommitted work it asks as usual, and it never merges.
- **Branch integration is opt-in per call.** Users who want to do PRs by hand pick C; users on solo features pick B; teams with PR review pick A. The skill doesn't enforce a workflow — it offers options.

---

## Discovers late drift during completion

Sometimes verify wasn't run, or it was run too early, and the completion phase exposes drift. The skill detects, reports, and routes — it doesn't try to silently paper over the gaps.

### Setup

`scheduled-reports` finished `feature-implement` last week. The dev tested locally, didn't run `feature-verify`, and is wrapping up now. In the intervening days they made one "small" hotfix on the feature branch — added a retry-on-503 to the email sender — without updating tech-spec.

### Invocation

```
/myspec:feature-complete scheduled-reports
```

### Skill flow

#### Phase 1 — Docs sync

1. **Read current state**: tech-spec.md `based_on_spec_version: 2`, status `draft`, 11 implementation steps. The file predates the outline format, so the steps are still a `[x]` checkbox list.
2. **Validate Implementation Steps**: all 11 match what shipped ✓.
3. **Update File Inventory**: scans planned vs. actual. Finds drift:

   ```
   File Inventory reconciliation:

   Planned, exists ✓ (no change):  9 files
   Planned, exists ✓ (path drift): 0 files

   In codebase, NOT in inventory:
   - src/features/scheduled-reports/email-retry.ts          (123 lines, recent)
   - src/features/scheduled-reports/__tests__/email-retry.test.ts (recent)

   This looks like work done outside the implementation plan. Two
   possibilities:

   - It was a small fix that should be folded into the existing tech-spec
     (add to File Inventory, mention in Architecture/Implementation Steps).
   - It was significant enough to warrant a feature-update bump (changes
     reliability behavior, may affect SLAs documented in spec).

   How should I handle it?
   ```

   The skill paused here — it's not going to invent inventory rows or fabricate ADRs.

   User explains: it's a 503-retry shim, ~30 lines of real logic + tests, behavior is "retry up to 3 times with backoff on transient SMTP 5xx." This adjusts the failure-handling ADR (ADR-3 in tech-spec).

   The skill responds:

   > That's borderline — the behavior change tightens the existing failure-handling ADR rather than adding a new capability. I can fold it in here, but it'll require:
   >
   > - Adding 2 files to File Inventory (Action: Create)
   > - Updating ADR-3's "Decision" to mention the 503-retry behavior explicitly
   > - Adding 1 implementation step to the outline
   > - Bumping `tech-spec.md` `last_updated`
   >
   > spec.md doesn't need a change — the user-visible behavior is the same.
   >
   > Alternatively, if you'd rather track this as its own delta (cleaner audit trail), I can stop here and you can run `/myspec:feature-update scheduled-reports` to bump spec_version and tech-spec accordingly.

   User picks "fold it in" (the change is small enough that a separate update would be ceremony).

4. **Document decisions made**: ADR-3 updated. The 503-retry policy is appended to the Decision text with a note "(refined during implementation, see commit abc123)."

5. **Update frontmatter**: `tech-spec.md` `last_updated: 2026-04-30`, status flipped to `complete`.

6. **Update Feature Manifest**: status `complete`, phase 2.

7. **Archive plan**: moves to `plans/2026-04-30-scheduled-reports-v1.md`. CHANGELOG row notes the late inclusion: "Folded in 503-retry shim during completion (see ADR-3)."

8. **Cross-reference check**: `notification-system/dependencies.md` lists `scheduled-reports` as dependent — no change needed since the contract is unchanged.

9. **Topology check**: the feature added `packages/retry-shim`, so the skill runs the audit:

   ```
   HIGH     workspace member "packages/retry-shim" (@acme/retry-shim) is not in the topology file
            fix:   add it under apps: or packages: with path: packages/retry-shim
   ```

   It reads the new package's `package.json` and entry file and adds a real entry — `purpose: 503 retry shim for the reports webhook`, `stack: [TypeScript]` — rather than a `TODO`. Re-running the audit is clean. Had the audit exited 3, or printed a NOT CHECKED block covering workspace members, the skill would say so in the completion summary instead of claiming the file is current.

10. **Compact tech-spec.md**: converts the 12-item checkbox list to a numbered outline, and deletes the v1 delivery-window decision marked "superseded by ADR-3", leaving only ADR-3. Architecture, interfaces, and edge cases stay. The CHANGELOG row from step 7 now ends `Compacted tech-spec.md.`

#### Phase 2 — Verification

Every required check passes.

#### Phase 2b — Comprehension (optional)

The skill offers the comprehension pass; the user picks Skip.

#### Phase 3 — Branch integration

Standard PR flow.

### Result

- Tech-spec File Inventory updated (+2 files).
- ADR-3 refined to capture the 503-retry behavior.
- Plan archived; CHANGELOG row notes the late inclusion and the compaction.
- tech-spec.md compacted: checkbox list became a numbered outline, superseded decision removed.
- PR opened.

The skill ends with:

> Completion done. **Recommendation**: next time, run `/myspec:feature-verify scheduled-reports` before `/myspec:feature-complete` — verify would have caught the inventory mismatch earlier and given you a chance to handle it cleanly. The fix here was small, but for larger drifts the right path is `/myspec:feature-update` first.

### Why this example matters

- **The skill won't silently fabricate.** It detects the inventory drift and asks the user to classify the missing files. This is the difference between completion-as-bookkeeping and completion-as-rubber-stamp.
- **Decision-tier prompts are real.** "Fold it in" vs. "treat as a feature-update" is a judgment call about audit-trail granularity. The skill explains the consequences and lets the user choose.
- **Late-stage ADR refinement is a normal pattern.** Fixes during implementation often refine an existing decision rather than introducing a new one — the skill handles "amend ADR-3" cleanly.
- **The trailing recommendation is non-judgmental.** No "you should have..." — just a note about what would have caught this earlier. Useful for next time, no lecture.
