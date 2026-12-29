---
title: "Global Pre-flight Checklist"
purpose: "Preventive checks before starting any work"
feature: "global"
updated: 2026-12-27
---

# Pre-flight Checklist (Global)

Run these checks before starting work on any feature or task.

> **Tiered**: Full preflight for significant work (features, multi-file changes, debugging). For trivial changes (single-file fix, typo, config), read `maintainer/memory/index.md` directly and skip this checklist.

<!-- myspec:framework-start -->

## Always

- [ ] Read `maintainer/memory/index.md` (Layer 1 global index) for critical patterns to avoid
  → **Verify**: Can name 1 anti-pattern relevant to current task
- [ ] Check `.claude/state/sessions/*.md` for existing sessions (yours lists a path you edited under `## Files touched`):
  - If one is related to this work → Ask user: resume it or complete it first?
  - Other sessions' logs → report them and suggest `/myspec:session-clean`, which owns the age policy; never touch them yourself
  → **Verify**: No conflicting active session

## Before Implementation

- [ ] Verify spec is approved (check `status:` in frontmatter)
- [ ] Check `maintainer/features/{feature}/dependencies.md` for affected features
- [ ] Scan centralized memory indexes for relevant memories:
  - [ ] `maintainer/memory/procedural/index.md` — how-to patterns and workflows
  - [ ] `maintainer/memory/semantic/index.md` — facts, concepts, anti-patterns
  - [ ] `maintainer/memory/episodic/index.md` — past session outcomes and lessons
  → **Verify**: Scanned the Hook column for keyword matches to current task
- [ ] Run anchor checks on loaded memories — if anchored file/pattern missing, flag as stale

## Before Risky Changes

Warn the user and offer to commit current state before any of these — they are easy to lose track of and hard to bisect later:
- Refactor working code
- Change component lifecycle/mounting
- Modify state management
- Touch integration points

Template: "This change touches [X]. Recommend committing current state first."

## During Work

- [ ] Ensure a session file exists at `.claude/state/sessions/{session_id}.md` (auto-created on first code edit, Bash writes included; for non-code sessions use `/myspec:session-start`)
- [ ] After each significant action, append a row to the session log table with the myspec plugin's `lib/session-log.sh row` (flags: `/myspec:session-start`, "Session Logging Guidelines"), never with Edit: the log is in the main checkout, which refuses Edit from an entered worktree. Attempt increments on a repeated approach, Result is ✅ / ❌ / 💡, Type is P / S / E
- [ ] Scan `maintainer/memory/` indexes when encountering errors

## Escalation Triggers

Pause and ask the user when any of these occur — past 2–3 attempts on the same surface, more iteration usually masks a misdiagnosis rather than converging on a fix:

| Trigger | Detection |
|---------|-----------|
| Repetition | Same file edited 3+ times without success |
| Same error | Same error appears after 2+ different fixes |
| Reversion | About to try a previously-failed approach |
| Complexity spiral | Adding workarounds without understanding root cause |
| User redirect | User has corrected approach 2+ times |

Template: "I've made {N} attempts without success. What I've tried: [list]. Should we review the session log, check for patterns, or take a different approach?"

## Completing Work

- [ ] Verify before claiming: run the check, read the output, then record the result — "should work" is not a result (`/myspec:session-complete` carries the claim/evidence table)
- [ ] Set your session file's status to `completed` (own file in `.claude/state/sessions/`)
- [ ] Fill `Outcome` section in session log
- [ ] Ask user: "Should we create a memory from this session?"
- [ ] Archive the session log in the main checkout, never a linked worktree (all of this is what `/myspec:session-complete` does)

<!-- myspec:framework-end -->

<!-- myspec:project-start -->

## After Implementation (Feature Work)

When completing implementation of a feature or sub-feature:

- [ ] **Verify implementation works** (run project verification commands):
  - [ ] Run type checking — verify no type errors
  - [ ] Run tests — verify all tests pass
  - [ ] Run app if applicable — verify feature works
- [ ] Update `maintainer/features/{feature}/tech-spec.md`:
  - [ ] Reconcile the Implementation Steps outline with what shipped (no checkboxes: progress lives in implementation-plan.md)
  - [ ] Update File Inventory with actual files created/modified
  - [ ] Document any decisions that changed from original plan
  - [ ] Update `last_updated` date
  - [ ] If approach changed significantly, update Architecture section
- [ ] Update `maintainer/features/index.yaml`:
  - [ ] Change status: `draft` → `in-progress` → `complete` (as appropriate)
  - [ ] Replace (never append to) `note:` — one line, ≤150 chars, current state only (partial completion, deferred scope); no history, PR state, or SHAs
- [ ] If spec changed during implementation:
  - [ ] Bump `spec_version` in spec.md
  - [ ] Update `based_on_spec_version` in tech-spec.md
- [ ] Update `dependencies.md` if new dependencies discovered

<!-- myspec:project-end -->
