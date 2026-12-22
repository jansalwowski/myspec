# Review Output Conventions

Shared format for all review skills (feature-spec-review, feature-tech-spec-review, feature-implement-review, skill-verify). Each skill defines its own severity *definitions* and gate ("must fix before") — the output shapes below are common.

## Findings Table

One row per finding, grouped Critical → High → Medium → Low:

```markdown
| Severity | Dimension | Issue | File | Line(s) | Finding |
|----------|-----------|-------|------|---------|---------|
| High | {dimension} | {short issue} | {file} | {n-m or —} | {one-sentence finding with the concrete evidence} |
```

(skill-verify reviews a single file — it uses `Category` for `Dimension` and drops the `File` column.)

## Fix Proposals

One block per proposed fix:

```markdown
## Fix {N}: {short title} ({Severity}) [auto-fix | requires confirmation]

**File**: {file}:{lines}
**Issue**: {one sentence}

- {current text/code}
+ {proposed text/code}

**Rationale**: {one sentence — why this fix, not what it does}
```

## Tagging and application rules

This is the one definition of `[auto-fix]` for every review skill. A skill may list its own examples, never a wider scope.

- `[auto-fix]` — apply immediately without asking. Two kinds:
  - **Mechanical**, in any file: meaning-preserving (typos, formatting, frontmatter dates, an empty heading for a missing required section).
  - **Settled**, only for a Medium or Low finding in the document under review, while it is `status: draft`: a line already states the behavior, and the fix makes the document testable, consistent or complete about it. A spec review covers spec.md and dependencies.md, which follows spec.md's status, and only a spec.md line settles a fix there. A tech-spec review covers tech-spec.md only, and a line of spec.md or tech-spec.md settles it. An Open Questions entry, or a line that rests on its default, settles nothing: nobody confirmed it. Examples: an acceptance criterion or test for a stated requirement, a missing step dependency, a missing File Inventory row, a vague line made exact with what another line says. Start the **Rationale** with `Settled by {REQ-ID or file:line}`. When no line settles it, it is not this kind.
- `[requires confirmation]` — anything changing meaning, scope, structure, or strategy: show the proposal and WAIT for explicit approval. Outside the settled kind, adding content (a requirement, an edge case, a step) or rewording unclear text changes meaning, so it belongs here. So does any fix that picks a behavior, a limit or an error result the document leaves open, however small. When in doubt, use this tag. End such proposals with `**ACTION REQUIRED**: Confirm or reject before proceeding.`
- When the user asked for a review without edits, apply nothing, `[auto-fix]` included: list the fixes.
- List the settled fixes you applied, each with the line that settles it, before you ask for the approval, and say that the user can undo any of them. When an answer undoes one, revert it first, then act on the rest of the answer.
- Apply settled fixes in the first review round only: the second round checks them. No round checks a settled fix found in the second, so ask about it like a `[requires confirmation]` fix.
- Never downgrade a severity to make a verdict look cleaner, or to turn a fix into `[auto-fix]`.
- Findings without a locatable line use `—` in Line(s), never a guessed number.
