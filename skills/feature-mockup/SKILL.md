---
name: "feature-mockup"
description: "Use when a feature needs mockups before tech design, or rough wireframes of layout or flow before the spec (--explore). Do NOT use for production UI (frontend-design), critique (feature-mockup-review), or featureless ideas (brainstorm)."
tags: [mockup, feature, design, ux, prototyping]
---

# Feature Mockups

Builds spec-validation mockups: static, design-system-default surfaces that prove a spec's flows before technical design. The workflow, guards, and traceability rules are technology-neutral; everything stack-specific (file format, component library, verify/preview commands, authoring idioms) comes from configuration. Mockups render the spec — they never carry aesthetic exploration (that is `frontend-design`'s job) and never touch production code.

**`--explore`** builds rough, greyscale, throwaway wireframes in `exploration/` instead, with most guards below relaxed: follow [references/explore.md](references/explore.md) and skip the rest of this file.

## Configuration

Two sources, both optional — configure with `/myspec:setup mockup`:

1. **`.myspec.json` `mockups` block** — machine config:

```json
{
  "mockups": {
    "extension": ".vue",
    "commands": {
      "verify": "<typecheck or lint command for the mockups>",
      "compileCheck": "curl -s \"http://localhost:{port}/@fs{absPath}\" -o /dev/null -w \"%{http_code}\"",
      "preview": "<dev-server command that serves the mockups>",
      "audit": "<shared-component reuse scan command>"
    },
    "siblingRoots": ["apps/web/src/components", "apps/web/src/pages"]
  }
}
```

   Every key is optional. `verify` = whole-suite check (typecheck/lint), must exit 0. `compileCheck` = per-file check (`{absPath}`, `{file}`, `{port}` placeholders), must report success. `preview` = dev-server command to run in the background. `audit` = shared-component reuse scan. `siblingRoots` = production directories to sweep for existing implementations of a surface.

2. **`${aiDir}/conventions/mockup-design.md`** — prose config: project hard guards, style baseline, allowed/forbidden imports, authoring idioms, data-model source, canonical reference mockups, and the append-only *Repeated user feedback* log. If missing, scaffold it with those section headings (empty) before building.

**No configuration present** → announce "no mockup configuration — universal guards only; run `/myspec:setup mockup` to configure", author mockups in the format the repo suggests (frontend stack's component format if one exists, self-contained HTML otherwise), and skip the verify/compile/audit steps with a note.

## Constraints (hard guards — non-negotiable)

| Concern | Rule |
|---|---|
| **Scope** | Only write inside `${aiDir}/features/{feature}/mockups/`. Production code is read-only context. |
| **No data-model changes** | Never edit schemas, migrations, API types, services, or validators. Mockups mirror the data model; they never move it. |
| **Design-system defaults** | Every UI element that can plausibly be a design-system/component-library element must be one, at default styling. No re-theming, no alternative libraries, no per-file subcomponents. No custom fonts, no custom CSS variables, no decorative texture — semantic tokens / system defaults only. |
| **Inline mock data only** | Mirror the real data model in local type/interface blocks with realistic sample data. Never import production data-layer, API-client, state-store, or router modules (the project's forbidden-import list lives in `mockup-design.md`). |
| **Reuse before reinventing** | Before authoring non-trivial chrome (navbar, footer, hero, pagination, top-section), run the configured `audit` command and check `${aiDir}/features/*/mockups/_*` and `_components/` for an existing shared implementation. Import it instead of re-rolling. |
| **Navigation = link** | Anything that would change the URL in production must be a real link element (`href="#mock-path"`). Never click-handler navigation shims, never a generic container styled as a link, never `role="link"` on a non-anchor. |
| **Variants vary structure, not style** | A/B/C variants of one surface differ in layout/IA only — same components, same tokens, same density baseline. Variants are never a vehicle for visual-style comparisons. |
| **Cross-mockup consistency** | New mockups copy structural idioms (component picks, density, spacing) from the reference mockup chosen in recon. Different style only if the user explicitly opts in. |
| **Real changes → handoff** | When mockup work surfaces a need for production code, schema, or design-system work, **append to the handoff list, do not implement**. |
| **Spec traceability** | Every interactive element, settings toggle, secondary action, and entire surface must map to a specific AC in `${aiDir}/features/{feature}/spec.md`, or to a REQ ID in brief mode (a spec.md with `stage: brief`). Unjustified surfaces are scope-creep candidates — drop them, or flag the spec gap and pause until resolved (brief mode: with the user's confirmation, add a REQ or an `[open]` Open Questions line to the brief instead). |
| **Destructive actions confirm** | Every destructive action (delete, archive, deactivate, force-publish) gets a confirmation modal that names the entity + blast radius and is disabled when usage blocks it. |
| **One primary CTA per surface** | Exactly one visually-primary action per mockup surface; secondary actions clearly subordinate. |
| **Project hard guards** | Every rule in `mockup-design.md` *Always* applies on top of this table; on conflict, the project file wins. |

## Workflow

### Phase 1 — Clarify

1. **Resolve feature.** Use any feature slug the user passed; otherwise ask "Which feature directory under `${aiDir}/features/`?". Verify `${aiDir}/features/{feature}/spec.md` exists — if not, refuse. **REQUIRED prerequisite:** `/myspec:feature-spec`, or `/myspec:feature-requirements` for a brief. A spec with `stage: brief` in its frontmatter (no ACs yet; shape in [the brief stage](../_shared/spec-template.md#brief-stage)) runs in **brief mode**: surfaces trace to its REQ IDs instead of ACs.
2. **Silent recon** — read these without asking the user. **Data-model/spec mismatches are the #1 source of rebuild rounds — never invent enum values or field names from a verbal description.** If the spec is ambiguous about a model shape, ask the user before guessing.
   - `.myspec.json` `mockups` block + `${aiDir}/conventions/mockup-design.md` (scaffold if missing; the *Repeated user feedback* section is authoritative override).
   - `${aiDir}/conventions/accessibility.md` if present — link-vs-button catalogue backing the navigation guard.
   - `${aiDir}/features/{feature}/spec.md` (+ parent feature's `spec.md` when sub-feature).
   - `${aiDir}/features/{feature}/seed.json` and `scenarios.md` if present (realistic sample data).
   - **Data-model slice** — read the project's authoritative model definitions (schema file, migrations, model classes — named under *Data model source* in `mockup-design.md`) for the models the spec references; copy exact enum values and field names into the inline mock types.
   - **Component-library surface** — the library's export index / component list (named in `mockup-design.md`), so every pick is a real component. If the *Component library* section pins a version (`Configured against: {package}@{version}`), compare it against the installed version (package.json / lockfile). On mismatch, stop before building: tell the user the mockup config predates the installed library and confirm the *Allowed imports* / *Detection patterns* sections still hold — or route to `/myspec:setup mockup` to regenerate.
   - **Reuse audit** — run the configured `audit` command if present and read its output. Then `find ${aiDir}/features -path '*/mockups/_*'` to list shared scaffolding files; for each that overlaps planned chrome, read it and plan to import rather than re-roll.
   - **Pick a reference mockup** for cross-mockup consistency: most-recent mockup in `${aiDir}/features/{feature}/mockups/` → most-recent project-wide mockup → the canonical references named in `mockup-design.md`. Read the chosen reference once.
   - `ls ${aiDir}/features/{feature}/mockups/` — list existing mockups.
   - `${aiDir}/features/{feature}/exploration/` if present — reference only: cite the layout the user picked there, never import or copy its files.
   - **Production sibling lookup** — for each surface you plan to build, sweep the configured `siblingRoots` for the production sibling component/page and read it. Capture: prop names, modal-vs-dropdown choice, dismissal UX, enum coverage, selection pattern. The mockup must *embrace* the existing flow, not reinvent it. No sibling → mark the surface `greenfield`. No `siblingRoots` configured → mark all surfaces `greenfield` and note it.
   - **Catalog skim — REQUIRED (conditional)** — read [../feature-mockup-review/references/README.md](../feature-mockup-review/references/README.md) (the review skill's load-trigger index) and skim every catalog whose trigger fires for the planned mockups; always skim `core.md` and `accessibility.md`. The review skill will check against these — building to them prevents the round-trip.
3. **Batched dossier — one `AskUserQuestion` call, ≤4 questions, recommended option first.** Each question is a *proposed answer* the user can accept, swap, or override via free input. Default set:
   - **Audience** — admin (dense, compact) / end-user (polished, roomy) / both
   - **Style match** — match `{reference-mockup-path}` (Recommended) / different style — describe via Other
   - **Devices** — desktop / desktop+mobile / mobile-only
   - **User-facing pain or intent** — propose 2–3 plausible framings drawn from the spec
   Drop questions the spec already answers unambiguously. Never exceed 4 questions per call.
4. **Propose inventory.** Numbered list, calibrated by the dossier. **Each entry must include**:
   - **Filename** + one-line rationale
   - **Source AC** — the specific AC from `spec.md` this surface satisfies (required — no AC = scope creep; drop it or flag the spec gap). Brief mode: **Source REQ**, a REQ ID
   - **Production sibling** — path from recon, or `greenfield`
   - **States covered** — which of empty / loading / error / partial / success this mockup renders, or "inherited from {sibling surface}". Data-driven surfaces with unmocked states are spec-coverage gaps, not silent omissions.
   - Existing mockups marked `(exists — update)`
   - **Contested surfaces** — where the spec admits multiple plausible IA paths — marked `(variants?)`

   After the user confirms the inventory, follow up with one `AskUserQuestion` covering only the `(variants?)` surfaces: "Build single / A+B / A+B+C for {Surface}?" Default = single. Confirm "go".

### Phase 2 — Build (per-file loop)

For each confirmed mockup, in order:

1. **Write** `${aiDir}/features/{feature}/mockups/{Name}{extension}` with:
   - **Title header** — a `title:` + `description:` comment block at the top, in the file format's comment syntax (preview tooling reads it; it is also the file's self-description).
   - **Authoring idioms** from `mockup-design.md` (structure order, helper style, typing discipline — whatever the project mandates).
   - **Inline mock types** mirroring the real data model; realistic sample data drawn from `seed.json` + `scenarios.md` when available — never Lorem ipsum.
   - **Static only** — no lifecycle/effect hooks, no network, no timers. Interaction state may be mocked with local reactive state when the surface's job is to demonstrate the interaction.
   - **States via preview controls** — switch loading / empty / error / modal states with one `controls: <name>=<default>|<opt2>|...` title-header line per control (first option is the default). Read the value once with `new URLSearchParams(window.location.search).get('<name>')` and fall back to the default. Never render a state toggle inside the mockup: reviewers read it as design, and it pushes the content down. Preview tooling without a controls toolbar: append `<name>=<value>` to the frame URL by hand.
   - **Modal surfaces** follow the project's modal mockup pattern from `mockup-design.md`, with all four dismissal paths wired (X + ESC + backdrop + Cancel).
2. **Verify.** Run the configured `verify` command. Fix errors, re-run until clean. Not configured → skip with a note.
3. **Compile-check.** If `preview` is configured, ensure the dev server is running from the checkout that holds the mockups (another checkout's server can 403 them under Vite `fs.allow`). If not, start it there in the background on a free port, record its PID or task id, and use its logged port for `{port}` and the URL. Run the configured `compileCheck` for the file — expect success; on failure read the dev-server log for the transform error and fix. Not configured → skip with a note.
4. **✓** — emit one-line progress (`{Name} · verify ✓ · compile ✓`), move to the next file.

**Variant pick.** For each surface built as variants, once all its variants are green, ask which one wins through `/myspec:visualize-options`, not AskUserQuestion: one option per variant, its preview an HTML rendering of that variant's layout. Delete the losing variant files and rename the winner to the surface name. Brief mode: record the pick as a `[decision]` line (Phase 3).

After all files: if the project's docs conventions require a `mockups/README.md` (see `mockup-design.md`), write or update it with the required frontmatter.

### Phase 3 — Iterate (stay open)

After all files green, emit "Built N mockups. What's next?" with the preview URL, and wait. Keep the preview up until wrap-up Step 4. If a project rule asks to stop servers at turn end, keep it up and tell the user its stop command; only a hook that blocks the turn may stop it, then give the restart command.

For each piece of feedback:
- **Visual / data / structure change** → edit affected files only → re-verify + re-compile-check only those files → ✓
- **Brief mode: a pick or settled question** → append `- [decision] {what was decided} (user)` to the spec's Open Questions
- **Hint of a real code, schema, or design-system need** ("we need a new field on X", "the API is missing Y", "no component exists for this") → DO NOT implement → append to **handoff list**

Loop until the user says "done", "wrap up", or shifts topic.

### Wrap up

Four steps in order.

#### Step 1 — Rule extraction (conditional)

Review the iteration log for *the same correction applied 2+ times in this session* (e.g. a token substitution repeated across files, a component-pick correction, a layout rule). If at least one such pattern exists, frame it as a one-line rule and ask:

```
AskUserQuestion:
  question: "Save '{rule}' to ${aiDir}/conventions/mockup-design.md?"
  options:
    - "Yes, save as-is (Recommended)" — appends to *Repeated user feedback*
    - "Edit before saving" — agent shows the proposed entry, user revises
    - "No, skip this one" — drops it
```

When saving, append under *Repeated user feedback* using that file's documented format (date · rule · Why · How to apply · session ref). One AskUserQuestion per rule, max 4 rules per session — defer the rest.

If no pattern crosses the 2× threshold, skip this step silently.

#### Step 2 — Commit prompt

```
AskUserQuestion:
  question: "Commit {N} mockups now?"
  options:
    - "Yes — `mockup({feature}): {N} surfaces — {comma-list-of-names}` (Recommended)"
    - "Yes, but let me write the message"
    - "No, leave staged"
```

Stage only `${aiDir}/features/{feature}/mockups/**`, any `mockup-design.md` updates from Step 1, and `spec.md` when this session changed it (`[decision]` lines, a new REQ or `[open]` line). Never `git add -A`. Use the project's standard commit footer. Confirm with `git status` after the commit.

#### Step 3 — Handoff list

Print the handoff list (if any):

```
## Real changes surfaced during mockup work

1. **{topic}** — {one-line description}
   → Hand off to: `/myspec:{skill}` ({rationale})
```

**Handoff routing:**
- Data-model field/relation/migration → `/myspec:feature-tech-spec`
- Spec changes / new requirement → `/myspec:feature-update`
- Implementation tasks → `/myspec:feature-plan` → `/myspec:feature-implement`
- Missing design-system component → design-system maintainer (no skill — manual)

#### Step 4 — Stop the preview

Stop each preview this session started and check its port is free; leave others running.

## Patterns

### Title header (default: HTML-comment frontmatter)

```
<!--
title: {Feature name} · {Surface name}
description: {One-sentence description of what's mocked}
controls: {name}={default}|{option}|...
-->
```

Use the comment syntax of the mockup's file format; keep the `title:` / `description:` keys — the default preview tooling parses them for navigation, and renders each `controls:` line as a toolbar switch outside the frame. Add a `controls:` line only for a state the mockup reads from the URL; a mockup with one state has none.

### Sharing a component across mockups

When the same chrome surfaces in two or more features (navbar, footer, hero, pagination), promote it once instead of re-rolling:

1. Pick the feature that conceptually owns it. Create the directory + `spec.md` stub if missing.
2. Save it as `${aiDir}/features/{feature}/mockups/_{Name}{extension}` (or under `_components/`). The `_` prefix keeps it out of preview navigation.
3. Other mockups import it via the project's mockup alias (see `mockup-design.md`).
4. When it stabilizes, graduate it to the design system via the handoff list — never directly.

## Verification checklist

- [ ] Configured `verify` command exits 0 for the suite (or its absence was noted)
- [ ] Configured `compileCheck` passed per file (or its absence was noted)
- [ ] Every file imports only from the allowed list in `mockup-design.md`; zero production data-layer/state/router imports
- [ ] Authoring idioms from `mockup-design.md` applied (helper style, typing, structure order)
- [ ] No custom fonts, no custom CSS variables, no re-theming — design-system defaults only
- [ ] Realistic sample data mirroring the real data model, not Lorem ipsum; enum values copied, not invented
- [ ] Title header present in every mockup file
- [ ] States switch through `controls:` lines read from the URL — no state toggle rendered inside a mockup
- [ ] Every navigational element is a real link with `href="#mock-path"` — no click-handler nav shims
- [ ] Variants of the same surface differ in layout/IA only — same components, tokens, density
- [ ] Every new mockup matches the reference mockup's structural idioms unless the user opted out
- [ ] Phase 1 used a single batched `AskUserQuestion` (≤4 questions) for the dossier
- [ ] Reuse audit ran (or was noted absent); overlapping chrome imported, not re-rolled
- [ ] Every mockup surface maps to ≥1 spec.md AC, or REQ ID in brief mode (Source AC / Source REQ populated in inventory)
- [ ] Brief mode: every pick and settled question appended as a `[decision] … (user)` line
- [ ] Production sibling located + read for each non-`greenfield` surface; deviations deliberate and noted
- [ ] States planned at inventory time match states mocked (or inherited / handed off)
- [ ] Every destructive action has a confirmation modal mocked (or linked in the inventory)
- [ ] Every modal has all four dismissal paths wired (X + ESC + backdrop + Cancel)
- [ ] Every form has Submit + Cancel + default focus on first field
- [ ] Exactly one visually-primary CTA per surface
- [ ] Wrap up ran rule extraction (if ≥2× repeats), the commit prompt, and printed the handoff list — in that order

## Integration

**Requires** [REQUIRED]: `/myspec:feature-spec` or `/myspec:feature-requirements` — a spec.md (full or brief stage) must exist before mocking; `--explore` needs none.
**Configured by** [OPTIONAL]: `/myspec:setup mockup` — writes `${aiDir}/conventions/mockup-design.md` and the `.myspec.json` `mockups` block; can install the default preview app.
**Next** [OPTIONAL]: `/myspec:feature-mockup-review` — audit the built mockups before tech design.
**Then** [REQUIRED]: `/myspec:feature-tech-spec` — once the spec is visually validated; a brief-stage spec first goes to `/myspec:feature-spec {feature}` to be completed.
