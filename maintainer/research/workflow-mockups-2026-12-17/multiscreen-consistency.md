---
title: "Workflow mockups research: multi-screen consistency in design and AI tools"
created: 2026-12-17
---

# 07 - Keeping multi-screen prototypes consistent and complete (designers + AI tools)

Legend: [F] = page fetched and read. [S] = seen only as a search-result snippet, not opened. [I] = my inference, no source.

## A. Designer practice

### Flow first, screens second
- Balsamiq wireflow steps [F] https://balsamiq.com/learn/articles/wireflows/
  1. Start with words: user goal + simplest path (short story or task flow).
  2. Sketch key screens; mark task start and end; "Focus on the screens where something in the interface changes".
  3. Connect with arrows; add decision points ("what happens if the user clicks Back instead of Continue").
  4. Review for missing steps, dead ends, confusing parts, before mockups or code.
  - Include error states (wrong code, email already registered, resend) and edge-case paths; "help you catch gaps or edge cases early".
  - Keep low-fidelity: changes are cheapest before mockups.
- NN/g "Wireflows" [F] https://www.nngroup.com/articles/wireflows/
  - Wireflow = wireframe layouts + flowchart arrows. Arrow points at the exact trigger element, then at the next screen or state.
  - Show feedback as a step (confirmation, error message), not only page changes.
  - Can show only the part of the screen that changes.
  - Best for dynamic, app-like flows (cart, checkout, configurators, filters); weak for many static linked pages.
  - Flowcharts document logic exhaustively but lose page context; wireframes show layout but not change or feedback.
- Uizard on wireflow vs prototype [S] https://uizard.io/blog/wireflows-wireframe-flow-visualization-for-apps-and-webpages/ : wireflow = static descriptors of interactions; low-fi prototype = the same interactions clickable.
- uxdesign.cc "The new wireframes: user flows" - 403, not read. [unverified]

### Screen inventory
- No source found that defines a "screen inventory" for a flow (searched). Closest: cognitive walkthrough logged per flow step (flow, step number, failed question, screenshot) [S] search snippets, sources unclear. [unverified]
- dev.to playbook [F] (vendor-biased, Sketchflow): screen list is derived from the flows; 3-6 core actions become top-level screens; "Too many screens, each with one element" is a common failure. https://dev.to/fan-song/how-to-generate-a-multi-screen-design-from-one-text-prompt-2026-playbook-62d

### State matrix (screen x state)
- nqui STATES.md [F] https://cdn.jsdelivr.net/npm/@nqlib/nqui@0.6.3/docs/nqui-skills/STATES.md
  - Lists/tables: idle, loading, empty, error. Forms: idle, focus, validation-error, submitting, success, server-error (often missed: submitting; field vs server errors). Async views add refreshing. Modals: blocked-by-pending-action.
  - Design transitions, not only states. Form submit: idle -> submitting (button spinner, form disabled) -> success+navigate/reset OR inline error that KEEPS user values.
- Other checklists [S]: failed load must never look like a friendly empty state; partial failure shows error only in the affected section; add filtered-to-nothing, offline, long names, large counts. (ui-skills / tessl skill listings, uxdesign.cc https://uxdesign.cc/designing-for-different-ui-states-87d60130f85f)
- plannotator [F]: keep a `states.md` that "names each state, its trigger, visible result, and available action". https://docs.plannotator.ai/learn/code-context/html-wireframes-and-prototypes-for-coding-agents.md

### Shared data model across screens
- dev.to playbook [F]: define 3-7 data objects with 2-3 fields each before generating. "Without data, the AI generates screens that look right but don't connect." Missing objects -> broken links (button opens generic list instead of the needed screen).
- Lovable docs [S]: project knowledge should hold purpose, key features, DB schema overview, domain terms; written like onboarding notes; max 10,000 chars. https://docs.lovable.dev/features/knowledge

### Shared components / design contract
- "Vercel design drift" [F] https://blog.mean.ceo/vercel-design-drift
  - Per-page prompting causes drift: each screen fine alone, mismatched together. Worst in checkout, booking, pricing flows.
  - Fix: short design contract before next prompt: tokens (color, type, spacing, radius, shadow), allowed components, rules for states, mobile, a11y, copy. Every prompt: reuse existing components and named tokens.
  - Order: reuse pass -> token pass -> polish. "Polish before reuse creates a prettier mess."
- dev.to playbook [F]: one style anchor (one reference product) beats several adjectives.

### Clickable prototypes that link screens (Figma)
- Flows [S] https://help.figma.com/hc/en-us/articles/360039823894 : flow = set of connected frames with one starting point; many flows per page; a frame can be in several flows but has one starting point. Forum: flows do not cross pages [S].
- State management [F] https://help.figma.com/hc/en-us/articles/14397859494295 : memorization (object reopens in last state), sharing (matching layer names pass state to next frame; frames match by name prefix "Checkout / 1", "Checkout / 2"), reset (scroll, component, video) per interaction.
- Variables [S] https://help.figma.com/hc/en-us/articles/14506587589399 : string/number/boolean variables + Conditional action; form example shows error frame vs success frame on submit. Forum users [S]: conditionals need a trigger; no real text input.
- Lesson [I]: even Figma had to add cross-frame shared state and naming conventions to make multi-step prototypes behave; per-frame islands are the default failure.

## B. AI tools and how they handle consistency

| Tool | Approach | Consistency mechanism | Known problems |
|---|---|---|---|
| Relume | Prompt -> editable sitemap (pages + section briefs) -> wireframes from 1000+ component library -> style guide | Structure fixed first; components from one library | Website-oriented (pages, not app states). [S] https://www.relume.io/resources/docs/building-a-sitemap-with-ai , https://relume.io/resources/docs/how-to-create-and-edit-wireframes-in-the-relume-site-builder |
| Google Stitch | Prompt -> screens (newer: up to 5 at once) [S] | Design system panel / DESIGN.md; multi-select screens and apply one theme prompt [S] | Forum [F]: each screen gets different header, nav, icons, spacing; reply: "the model treats each screen as a brand-new, isolated canvas". https://discuss.ai.google.dev/t/inconsistencia-en-el-ui/169361 . Review [F] (competitor bias): screens 3 and 4 "nearly identical instead of progressing to a confirmation state", token drift by screen 4. https://uxmagic.ai/blog/google-stitch-review-2026 . Feature request for project-level component reuse [S] https://discuss.ai.google.dev/t/support-project-level-component-extraction-and-reuse-in-stitch-to-improve-ui-consistency-across-generated-screens/138485 |
| Uizard Autodesigner | One prompt + device type -> connected multi-screen project | Theme generator applied to whole project [S] | No source confirms cross-screen consistency. https://uizard.io/blog/how-to-generate-a-multi-screen-app-design-from-a-text-prompt/ [S] |
| v0 | Chat -> React/Next code | Design system registry (shadcn registry: components, blocks, tokens); Design Systems 2.0 import [S] https://v0.app/docs/design-systems ; shared root layout.tsx for nav (3rd-party [S]) | Per-page prompting drift (see A). Several chats cannot easily join one project [S] community thread |
| Lovable | Chat -> app code | Plan mode (plan before code, editable) + project knowledge file [S] https://docs.lovable.dev/features/knowledge | No file lock; constrain scope in prompt [S] |
| Bolt | Chat -> app code | Plan Mode from first prompt; one workflow's details in one prompt, separate workflows separate prompts [S] https://support.bolt.new/best-practices/plan-mode , https://bolt.new/blog/prompting-guide | - |
| Figma Make | Prompt -> code prototype | "leverage your own components" [S] https://www.figma.com/blog/8-ways-to-build-with-figma-make/ | Hard to jump to a page; layout of a page can be accidentally edited [S] forum |
| Sketchflow (via biased article) | Workflow canvas before screens | Flow approved first | vendor claims only [F] dev.to |

### Cross-tool lessons
- Plan/structure before generation is now the norm: Relume sitemap, Lovable and Bolt Plan Mode, Sketchflow workflow canvas.
- Context loss between screens is the root cause of drift (Stitch forum, UXMagic review, design-drift post). Fix = a persistent, written artifact every screen reads: DESIGN.md / design system / knowledge file / registry.
- Generation per screen loses step-level flow awareness: duplicated steps, missing confirmation, wrong targets (Stitch review, dev.to "broken links").
- Check flow before pixels: "Fix flow problems at the flow level, not by nudging pixels" (dev.to [F]).
- Regenerate only when the fix is in the prompt; after 3+ regenerations that change unrelated screens, switch to direct edits (dev.to [F]).
- Real copy on headline, main CTA and empty state of each main screen (dev.to [F]).
- Verification: model saying "implemented" is not proof; open the artifact and run the acceptance cases; agent compares artifact against brief.md + states.md and reports contradictions (plannotator [F]).
- Keyboard operability of prototypes (WCAG 2.2) and aria-live for state changes (plannotator [F]).

## C. Artifact structure: one HTML with step router vs one file per screen

Evidence:
- plannotator [F]: example uses one self-contained HTML with modes; "Separate files also work, but shared content can drift unless the agent updates each copy deliberately." Supporting docs stay separate: brief.md, states.md, review-notes.md.
- agensi clickable-html-prototype skill [F]: one file; screens = `<div class="page">`; `go(id)` / `goBack()` with real history stack + keyboard nav; global `S` state object; `NAV_TREE` so "structural changes don't break journey flows". https://www.agensi.io/skills/clickable-html-prototype
- Prompt library / guide [S]: "ALL of them live in the same file, switched by JavaScript (clicks on hotspots, hash routing). NEVER one HTML per screen." https://academy.techpresso.co/prompts/claude-prompts-prototypes and similar (exact source of quote not confirmed).
- Hash routing works from any static host with no server config [S] https://dev.to/thedevdrawer/single-page-application-routing-using-hash-or-url-9jh . Separate pages reset JS state on each load; shared state must go to localStorage/sessionStorage [S + I].
- No source found that recommends per-screen files for multi-step flows.

### Option 1: single HTML, step router, shared state object
Pros
- One state object -> data entered in step 1 shows up in step 4 summary; branches driven by real values.
- One nav map (route table) = machine-checkable: every route reachable, every button targets an existing route, no dead ends.
- Shared header, progress indicator, components and tokens defined once -> no drift.
- State switcher (e.g. `?state=error` or a dev toolbar) can expose every screen x state cell for review and screenshots.
- Back/forward + deep links via hash; opens from file:// and static hosts.
Cons
- File grows large; harder for an agent to edit one screen without touching others; larger edit diffs.
- One JS error breaks the whole prototype.
- Per-screen review links need deep-link routes (hash) to exist.
- Diverges from existing one-mockup-per-screen convention (migration/compat cost) [I].

### Option 2: one file per screen, linked
Pros
- Small files; easy per-screen edit, review, and diff; fits current feature-mockup output [I].
- Failure of one screen is isolated.
Cons
- Shared chrome and tokens are copied -> drift (plannotator; Stitch forum is the same failure in another medium).
- No shared state without localStorage glue; summaries and branches become fake and inconsistent.
- Links are strings across files; broken targets and orphan screens are easy and only visible by crawling.
- Each screen generated alone -> no step-level awareness (duplicate steps, missing confirmation).

### Option 3 (hybrid) [I]
- Shared `flow.json` / spec (routes, transitions, data model, states) + shared `tokens.css` + `components.js`; screens as separate fragments assembled into one HTML router at build. Keeps edits small and state/nav single-sourced. Adds a build step.

## D. Recommendation for feature-mockup-workflow [I, grounded in above]
1. Flow artifact first (words -> flow -> wireflow), reviewed before any screen: goal, start/end, steps, decision points, back paths, error and edge paths.
2. Derive screen inventory from the flow; every flow node maps to a screen or in-screen state; every screen maps back to a node.
3. Data model: 3-7 objects with fields; each screen declares which fields it reads and writes.
4. State matrix: screen x {idle, loading, empty, validation-error, submitting, server-error, success} with trigger, visible result, available action (states.md pattern).
5. Design contract: tokens + allowed components + shared chrome, written once.
6. Build ONE HTML prototype: route table, shared state object, `go()`/`back()` with history + hash deep links, state switcher for review. Default to this for multi-step forms and wizards.
7. Validate mechanically: crawl route table (reachability, no dead ends, every button has a target, back works, data entered appears downstream), then check each matrix cell renders; then human/agent review vs flow + states docs.
8. Fix at flow level first, then reuse/token pass, then polish.
