---
name: "feature-tech-spec"
description: "Use when an approved feature needs its implementation designed in tech-spec.md. Requires an approved spec.md. Do NOT use to review a tech-spec (feature-tech-spec-review) or change an implemented one (feature-update)."
tags: [technical, specification, architecture, implementation]
---

# Feature Tech-Spec

## Prerequisites
- `${aiDir}/features/{feature}/spec.md` must exist with `status: approved`

## Arguments

- `/myspec:feature-tech-spec {feature}` — the workflow below.
- `--review` / `--no-review` — decides the auto-review in Step 1 for this tech-spec.

## Workflow

1. **Read the Product Spec**
   - Read `${aiDir}/features/{feature}/spec.md`
   - Note the current `spec_version`
   - Understand all requirements and acceptance criteria
   - Decide the auto-review: whether to review the tech-spec as soon as it is written. The first source that applies decides, and anything but the question is stated in one line ("Auto-review on, from your answer for the spec"):
     1. This request: `--review` / `--no-review`, or words about the review itself ("review it before you show me" is Yes; "I'll read the draft first" is No).
     2. The answer the user gave for this feature's spec earlier in this session: `feature-spec`'s auto-review question, its `--review` / `--no-review`, or words about the review. Do not ask again. A "No" that `feature-spec` took for the user because they wanted no questions is not such an answer.
     3. Autopilot ([`_shared/autopilot.md`](../_shared/autopilot.md)): Yes.
     4. The user wants no questions: No, they plan to read the draft first.
     5. Otherwise ask:
     ```
     question: "Run the tech-spec review automatically once the draft is written?"
     header:   "Auto-review"
     options:
       - "Yes, review before showing me (Recommended)" → Step 5 runs feature-tech-spec-review in a subagent, you see the reviewed draft
       - "No, show me the draft first"                  → Step 5 presents the draft; review stays a separate step
     ```

2. **Research Existing Patterns**
   - Examine similar implementations in the codebase
   - Check related features for consistency
   - Review database schema for related entities
   - **Enumerate reuse candidates** (feeds the `### Reuse audit` section in step 3):
     - This is **required**. A tech-spec that genuinely has nothing to reuse (a greenfield service, no shared surfaces yet) opts out with `<!-- myspec:reuse-audit skip: <reason> -->` in its own text instead of the section; there is no project-wide switch.
     - Read the topology file (`.myspec.json` → `topologyFile`, falling back to `backbone.yml` at the project root). If neither exists, enumerate surfaces by inspection instead of skipping.
     - Enumerate the project's shared surfaces:
       - Every top-level key under `packages:` — read its `path:` and `entry:` (or the package's index or entry module) for exported primitives.
       - Each app's `src:` entries that hold shared code (helpers, validators, hooks, services, base classes), if present. Read the directory's index or entry module if one exists.
       - If a surface key is absent from the topology file, skip that surface (do not fail).
     - For each surface, list the primitives relevant to this feature's scope. These become the rows of the reuse-audit table.

3. **Create Tech Spec Document**
   Create `${aiDir}/features/{feature}/tech-spec.md`:

```yaml
---
title: "{Feature Title} -- Technical Specification"
status: draft
based_on_spec_version: {spec_version from spec.md}
created: {TODAY}
last_updated: {TODAY}
verification_mode: visual   # optional: visual | api | data | mixed | none
---
```

tech-spec.md describes the design as it stands: architecture, interfaces, contracts, decisions in force, edge cases, files. It is never a task log. Progress lives in `implementation-plan.md` and history in `CHANGELOG.md`; a tech-spec that tracks either grows with every iteration and drifts from the code.

`verification_mode` names the medium a milestone's behavior is proven in — a browser, an endpoint, a query — so `feature-plan` can write checkpoint probes a separate executor runs at each milestone. Omit it and nothing changes. Set it (anything but `none`) and the conditional `### Test Hooks` section below becomes required.

Required sections:

### Architecture
- How this fits into the system
- Key components and their responsibilities
- Data flow as a Mermaid diagram when 3 or more components or actors take part, or the design has a state machine

### Reuse audit

Required (a tech-spec with nothing to reuse carries `<!-- myspec:reuse-audit skip: <reason> -->` instead). Comes before Key Interfaces because interface decisions depend on what is reused. Populate from the step-2 enumeration. At least one row.

| Candidate | Surface | Decision | Reason |
|-----------|---------|----------|--------|
| BaseDialog | packages/uikit | reuse | matches modal need in REQ-12 |
| parse_date_range | apps/api/lib/dates | skip | needs fiscal-week ranges outside its scope |

Rules (mechanically enforced by the `require-reuse-audit` hook when the tech-spec is created and whenever a write changes this section or the marker; also checked by `feature-tech-spec-review`):
- `Decision` is exactly `reuse` or `skip` — one token, no prose. A component reused with changes (a new parameter or mode) is `reuse`, with the change in `Reason`.
- `Reason` is mandatory for every `skip` row; optional for `reuse`.
- The marker needs a reason too: `<!-- myspec:reuse-audit skip: greenfield service, no shared surfaces yet -->`.
- Do not proceed to "Validate Alignment" with an empty audit.

### Key Interfaces / Types
```
// New interfaces and types this feature introduces (use the project's language)
EntityInput { field: Type, ... }
EntityOutput { ... }
```

### Implementation Steps
Short ordered outline, one line per step, numbered, no checkboxes. `feature-plan` expands each step into tasks. `feature-plan`'s Spec Coverage and `feature-tech-spec-review`'s Requirement Coverage cite steps by number.
1. Step with dependency notes
2. Step (depends on 1)
3. ...

A step that builds an eval suite or any check that starts model sessions (`claude plugin eval`, an LLM-judged test) delivers the files, reviewed. Running it is not part of the step: each run costs money, so the user or CI runs it, and `feature-plan` puts the command on a paid-check line rather than in a Verify or probe.

### Database Changes
```
// New models, tables, or field additions (use project's schema language)
Entity {
  id        ...
  // ...
}
```

### API Schema (if applicable)
```
// New API types, GraphQL schema, REST endpoints, etc.
type Entity {
  id: ID!
  # ...
}
```

### API Endpoints (if applicable)
| Method | Path | Purpose |
|--------|------|---------|
| POST | /api/... | Description |

### Test Hooks (required when `verification_mode` is set and not `none`)
The only handles a checkpoint probe may reference. Keep the four line labels exactly — `feature-tech-spec-review` and `feature-plan` read them by name.
- **Target:** how to serve what the probes hit — the project's own serve command on scratch config and the URL or entry point it exposes (`[scratch serve command]` → `[base URL or entry point]`; name an address the project's everyday dev server does not use; when `.myspec.json` sets `probes.portSource`, name the port by its slot in that source instead of a literal port)
- **Contract surface:** stable, refactor-tolerant handles — `visual`: the UI test tool's stable element identifiers and state attributes on the public surface (on the web `data-testid="report-row"`, `data-state="loading"`; in a native or terminal UI its accessibility identifiers or widget keys); `api`: request/response shapes; `data`: schema expectations. Never style classes, internal element structure, or private state.
- **Real inputs** (optional): a real corpus the feature's engine must handle, and the invariant it must hold (`fixtures/corpus/*.pdf` — rendered output byte-identical to base). Named here, every milestone touching that path gets a real-input probe.
- **Scratch environment** (required when `verification_mode` is `visual` or `mixed`, when *Real inputs* is named, or when any probe will mutate data): the concrete database, bucket (every bucket variable), and queue overrides the probes run under, plus the commands that migrate and seed the scratch database when the probes read it (feature-plan copies them into each milestone's Scratch setup line). The checklist they must satisfy is [`_shared/scratch-isolation.md`](../_shared/scratch-isolation.md).

### Decisions
Document key architectural decisions as ADRs:
- **Decision**: What was decided
- **Context**: Why this decision was needed
- **Alternatives**: What was considered, and why it was rejected. Add "left out by the user" to one that the user ruled out in this conversation: the reviewer sees only the files
- **Consequences**: Trade-offs

### Edge Cases
- Case 1: How handled
- Case 2: How handled

### File Inventory
| File | Action | Purpose |
|------|--------|---------|
| `path/to/file.ts` | Create | Description |
| `path/to/existing.ts` | Modify | What changes |

4. **Validate Alignment**
   - Ensure `based_on_spec_version` matches `spec.md`'s `spec_version`
   - All acceptance criteria have implementation paths
   - All requirements are addressed

5. **Present for Review**
   - **Auto-review off:** show the tech spec and ask for approval before implementation. In the same `AskUserQuestion` call, ask about the options the user has not heard of: each alternative that Decisions rejects, that would change what users see or can do, and that neither spec.md nor the user has decided. "The spec does not ask for it" is a gap in the spec, not a decision. An alternative that users cannot notice stays in the document only. With no such option, ask nothing about it.
     ```
     question: "The design leaves out: {each option, in the user's words}. Keep them out?"
     header:   "Left out"
     options:
       - "Keep them out (Recommended)" → add "left out by the user" ("left out by autopilot" under autopilot) to each one's Alternatives entry, after its technical reason if it has one
       - "Add to the spec"             → the tech-spec stays `draft`; run `/myspec:feature-update {feature}` with the options the user names
     ```
     "Add to the spec" wins over any approval, here and in the answers the review returns: start only `/myspec:feature-update`.
   - **Auto-review on:** invoke `/myspec:feature-tech-spec-review {feature} --from-author` before showing anything. Its reviewer subagent gets only the file paths, never this conversation. Its gates replace this step's approval: the user sees the findings with `[auto-fix]` fixes applied and listed, decides the `[requires confirmation]` fixes, and answers one question: approve the tech-spec, and what next. Then act on the answer: "Approve, then …" starts that stage, with one line that says so and no new question; "Approve and stop here" or "Keep as draft" ends the run. When Critical or High findings stay open, no question was asked: name them, recommend `/myspec:feature-tech-spec-review` once they are fixed, and stop.

## Verification Checklist

- [ ] `${aiDir}/features/{feature}/tech-spec.md` created with valid YAML frontmatter
- [ ] `based_on_spec_version` matches `spec_version` in spec.md
- [ ] Auto-review decided from the request, the earlier answer for the spec, autopilot, a no-questions request or the question, in that order (Step 1); when on, feature-tech-spec-review ran with `--from-author`
- [ ] The user was asked about each rejected alternative that users would notice and spec.md does not decide (Step 5, or the review)
- [ ] Every acceptance criterion from spec.md has at least one implementation step
- [ ] All implementation steps have dependency notes where applicable
- [ ] Implementation Steps is a numbered outline with no `[ ]`/`[x]` checkboxes
- [ ] File Inventory table covers all files to be created/modified
- [ ] `### Reuse audit` section present with >= 1 row; every `skip` row has a Reason (or the tech-spec carries `<!-- myspec:reuse-audit skip: <reason> -->`)
- [ ] Key Interfaces / Types section defines new types introduced
- [ ] Database Changes section present (or explicitly marked "None")
- [ ] If `verification_mode` is set and not `none`: `### Test Hooks` has Target and Contract surface (plus Scratch environment when the mode is `visual` / `mixed`, *Real inputs* is named, or a probe mutates data), with no style-class or internal-structure handles
- [ ] Run verification checks from `.claude/verification.json` — all pass

## Integration

**Called by:** `/myspec:feature-spec-review` or `/myspec:cross-spec-validation` (after spec is approved and optionally cross-validated)
**Next:** `/myspec:feature-tech-spec-review` — REQUIRED when the auto-review was off: it owns the draft → approved transition
**Next:** `/myspec:feature-plan` — REQUIRED: create execution-ready implementation plan from this tech-spec, once the tech-spec is approved
