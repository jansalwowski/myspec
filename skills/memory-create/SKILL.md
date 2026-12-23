---
name: "memory-create"
description: "Use when an approved insight needs writing to memory. Do NOT use for user-facing capture (memorize, memorify) or without approval."
---

# Memory Create

## Prerequisites

- Completed session log with `status: completed`, OR direct capture with user approval.

## Constraints

- Index entries contain keywords/topics ONLY — never solutions or procedures
- Memory files use type-appropriate format:
  - **Procedural**: Steps (do this, verify that)
  - **Semantic**: Facts (what is true, source, implication)
  - **Episodic**: Narrative (context, decision, outcome, consequence)
- Code-specific memories MUST include file + pattern anchors for staleness detection (pattern rules in Step 4)
- Set `related` to cross-reference memories discovered during the consolidation check; empty is fine for a first capture in a new area

## Workflow

### 1. Determine Memory Type

Based on caller input or session analysis:

- **Procedural**: A reusable pattern for how to do (or not do) something
- **Semantic**: A fact about the codebase, API, dependency, or environment
- **Episodic**: A significant event, decision, or outcome worth recording

### 2. Consolidation Check (ADD / UPDATE / NO-OP)

**Before claiming an ID or drafting a file, check whether the insight already exists.** This prevents append-style growth where related rules accumulate as separate entries that later sanitize has to merge.

1. Read `${aiDir}/memory/{type}/index.md` — scan the Hook column for overlap with the planned memory
2. For each candidate row, read the linked memory file body
3. Unless the calling skill already settled it, decide per [`_shared/check-or-memory.md`](../_shared/check-or-memory.md) whether a script could catch the mistake. If so, offer the check: in the Step 5 question on ADD and UPDATE, in the closing message on NO-OP. When the memory you found covers a mistake that was made again, say first that it did not prevent it.
4. Decide:
   - **NO-OP** — an existing memory already covers this. Tell the user "Already covered by `{id}` — open it?" and **stop without creating**.
   - **UPDATE** — an existing memory is close but missing this nuance. Propose a verbatim diff (new lines to append/insert into the existing file). **Do not create a new file**; bump the existing memory's `validated`/`verified` date instead. No ID is claimed.
   - **ADD** — truly novel. Proceed to Step 3.

Bias toward UPDATE when the rule overlaps; only ADD when the trigger scenario, anchor, or polarity meaningfully differs.

### 3. Claim an ID (ADD only)

```bash
"${CLAUDE_PLUGIN_ROOT}/lib/memory-claim-id.sh" <procedural|semantic|episodic>
```

Prints the claimed ID (e.g. `P053`) and nothing else. It runs the memory conformance check first, locks the main checkout, scans every worktree and every branch (local and remote), and records the claim before the file exists.

**Fail closed.** Never read the index and take the next free number: two sessions doing that pick the same ID, and because their rows land on different lines the tables auto-merge with no conflict. Every collision on record came from exactly that fallback, in a project where the script was absent or could not read the files.

| Result | Meaning | Do |
|--------|---------|----|
| Prints `P053` | Claimed | Use that ID |
| `No such file` — script missing | The plugin install is incomplete, or `CLAUDE_PLUGIN_ROOT` is unset | Stop. Tell the user to update or reinstall the myspec plugin, then retry |
| Exit 3 with `ERROR …` lines | Conformance errors: duplicate IDs, memories without `hook:`, malformed anchors | Stop. Show the errors. `memory-index.mjs --backfill` derives missing hooks; the rest are per-file fixes |
| Exit 1 — could not acquire the lock | Another session held it for > 10 s | Retry once; if it persists, report it |

In the stop cases, do not hand-pick an ID and do not create the file. If the user later abandons the draft, the claimed number stays unused — a gap in the sequence is harmless and there is nothing to release.

### 4. Draft Memory File

Use the type-appropriate template from `${aiDir}/.templates/memory-{type}.md`:

**If procedural:**
- Extract: problem, failed approaches, successful approach, root cause
- Structure as: Procedure (Do This) -> Why -> What Fails -> Verification
- Set `polarity`: positive (pattern to follow) or negative (anti-pattern)
- Set `triggers`: keywords from the problem space (error messages, component names, symptoms)
- Set `not_for`: 2-3 specific exclusions
- Add `anchors:` (file + pattern) only if code-specific; otherwise leave the key out, since the doctor warns on an empty one
- Set `related`: IDs of related semantic/episodic memories (e.g., ["S001", "E003"])

**If semantic:**
- Extract: the factual statement, source, implication
- Keep concise -- 1-3 sentences for the fact
- Set `topic`: domain keyword (e.g., google-maps, prisma, auth)
- Add `anchors:` (file + pattern) only if code-specific; otherwise leave the key out, since the doctor warns on an empty one
- Set `related`: IDs of related procedural/episodic memories (e.g., ["P009", "E001"])

**If episodic:**
- Extract: context, decision, outcome, consequence
- Set `outcome`: success | failure | partial | abandoned
- Set `persistent: true` only if this has indefinite relevance
- Default `persistent: false`: after 30 days `/myspec:memory-optimize` proposes to consolidate or expire it
- Add `anchors:` (file + pattern) only if code-specific; otherwise leave the key out, since the doctor warns on an empty one
- Set `related`: IDs of related procedural/semantic memories (e.g., ["P009", "S001"])

**Anchor patterns.** A pattern is a POSIX extended regex (`grep -E`), case-sensitive, matched one line at a time: `^` and `$` mean line start and end, and nothing matches across a line break. Write alternation as `|`; `\|`, `\+`, `\(` are literal characters, and so is a backslash inside brackets. Matching is by Unicode character, so `.` and `[[:alpha:]]` cover non-ASCII text. A pattern that appears literally on a line also counts, so `$this->load(` needs no escaping. Pick a line that names the thing (`^composer:`, `function resolveSkillName`), not one that spans lines. Check it before writing: `node "${CLAUDE_PLUGIN_ROOT}/lib/memory-anchor.mjs" <file> "<pattern>"` must exit 0 — the doctor and `memory-optimize` run the same check.

### 5. Present to User for Refinement

Set `hook:` in the draft's frontmatter: a one-line keyword/topic summary. **CRITICAL**: the hook shows keywords/topics/summaries ONLY, never solutions or procedures. It is what an agent scans; the file body is what it loads on a match.

Show the drafted memory in the reply and write nothing yet. Ask:
"Does this capture the key insight? Any adjustments?"

When Step 2 found a check, show its block under the draft and ask one question instead: "Save this note, make it a check, or both?" A plain yes saves the note only. "Check" writes no memory: print the block as the task and end this run.

Only a yes approves; requested changes get a revised draft and the same question. A reply that hands the choice back ("you decide", "I don't know", "your call") approves nothing: say whether you would save this draft and why, and ask again. If the user says no or hands it back a second time, write nothing for this memory, say so, and end this run. A calling skill goes on with its next candidate and its later steps.

### 6. Write the File, then Regenerate the Index

After approval, save the memory file (for UPDATE, the edited existing file) with the `validated`/`verified` date set. Then regenerate and verify:

```bash
node "${CLAUDE_PLUGIN_ROOT}/lib/memory-index.mjs"          # or `yarn memory:index` where wired up
node "${CLAUDE_PLUGIN_ROOT}/lib/memory-index.mjs" --check  # must print: memory indexes are up to date
```

The index tables are generated from the memory files on disk, so the row is derived from `hook:` rather than hand-written. The generator refuses to run while any memory lacks `hook:` — that is the check working, not a reason to edit the table by hand. If the generator is missing, the plugin install is incomplete: tell the user to update or reinstall the myspec plugin.

A merge conflict in `index.md` is not a merge to reason about — keep either side and re-run the generator.

### 7. Consider Layer 1 Promotion

Layer 1 is always in context, so it holds about 200 tokens: one line per critical memory, no pointer lines to the type indexes. Layer 2, each `${aiDir}/memory/{type}/index.md`, costs about 40 tokens per row and loads per task; memory bodies (Layer 3) load on demand. If the memory is critical enough to always be in context:
- Ask user: "Should this be promoted to the global index (${aiDir}/memory/index.md)?"
- Only "promote it", or a yes to your recommendation to promote, approves. A reply that hands the choice back ("you decide", "I don't know", "your call") approves nothing: say whether you would promote it and why, and ask again. If the user says no, agrees with a recommendation not to promote, or hands it back a second time, do not promote it, and say so.
- If yes: add one line, `- [ID](type/ID-slug.md) keywords`, under the section for its type: `## Critical Procedural (What NOT to Do)`, `## Must-Know Facts` (semantic) or `## Recent Significant Events` (episodic).

## Verification Checklist

- [ ] Memory type correctly identified (procedural/semantic/episodic)
- [ ] Consolidation check performed before any ID was claimed (ADD / UPDATE / NO-OP decision recorded)
- [ ] A mistake that a script could catch was offered as a check with its place; no check was written
- [ ] If UPDATE / NO-OP: no new file created, no ID claimed
- [ ] If ADD: memory file uses correct template from `${aiDir}/.templates/memory-{type}.md`
- [ ] ID came from `memory-claim-id.sh`; a missing script or an exit-3 refusal stopped the write instead of being worked around
- [ ] `hook:` set in frontmatter; index regenerated after the approved file was written, and `--check` clean
- [ ] Index row contains keywords/topics only — no solutions leaked
- [ ] `anchors` field set for code-specific memories; each pattern passes `memory-anchor.mjs`
- [ ] `related` field cross-references other memory types
- [ ] User approved the drafted memory before final write (nothing written after two hand-backs, and the user was told)
- [ ] `validated`/`verified` date set in frontmatter
- [ ] Promoted to Layer 1 only after a yes (not after a no or two hand-backs, and the user was told)

## When NOT to Use

- Session didn't reveal non-obvious insights
- Problem was a simple typo or configuration
- User declined memory creation
