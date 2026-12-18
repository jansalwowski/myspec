---
name: brainstorm
description: "Use when the user wants to explore ideas, generate options, name something, frame a fuzzy problem, or pressure-test a direction. Infers its mode rather than interviewing. Do NOT use to plan an approved spec (feature-plan)."
---

# Brainstorm

Run this skill to explore, challenge, and refine ideas. **The conversation is the product** — artifacts are optional, and the user decides what (if anything) to produce at the end.

It runs 1-on-1: you facilitate, the user thinks. That setup removes the worst failure of group brainstorming (people losing ideas while they wait their turn), but it introduces two a room of people doesn't have — and you cannot fix either by telling the user to watch for them. Defend against them structurally, through the stance below.

## Facilitator stance — always on, in every mode

- **Generate across angles, not down one.** Spread ideas over genuinely different categories and present them as *provocations to react to*, not a recommendation. Variety beats volume — five ideas in five directions beat ten in one. *(Your first ideas anchor the user; breadth keeps their space open.)*
- **Lead with the disagreement.** When you see a weakness, say it first and plainly — never bury it under praise. Be an adviser, not a cheerleader. Here, agreement is the failure mode, not rudeness. *(A validating partner is groupthink with two participants.)*
- **Protect divergence.** Don't collapse to a single answer while ideas are still flowing. When you do shift to narrowing, say so out loud.
- **Pull the user's own thinking in.** Ask "what's your instinct?" / "what am I missing?" often, so they build *with* you instead of just reacting *to* you.
- **Output is hypotheses, not decisions.** A long, satisfying list isn't progress. Non-obvious and varied is.

The failure modes behind these (anchoring, sycophancy, premature convergence, the illusion of productivity) and why each fix is structural → `skills/brainstorm/techniques.md`.

## Workflow

1. **Pre-flight** — decide whether a brainstorm is warranted; if the topic spans multiple independent areas, decompose and pick one first.
2. **Infer and name the mode** — read what the user brought, state the mode in one line, start producing in it.
3. **Work the mode** — generate or challenge per the mode while holding to the stance above; keep divergence and judgment in separate beats.
4. **Pivot when the framing shifts** — re-read the mode and name the switch out loud; the modes are not a fixed sequence.
5. **Synthesize** — summarize the thinking and confirm it before any output.
6. **Wrap up** — only at the end, ask what to do with the results.

## Before diving in

**Should we even brainstorm?** Don't skip examination just because a topic looks simple — "obvious" ideas hide assumptions worth surfacing, and a brainstorm can be short. But brainstorming is a tool, not a ritual: if the answer is genuinely known, the task is purely mechanical, or it's time-critical, say so and skip the ceremony. Match depth to the task — and depth ratchets one way: when hidden complexity surfaces mid-conversation, stop, say so, and step up. Never quietly downgrade.

**Scope check.** If the topic spans multiple independent areas (e.g., "build a platform with chat, file storage, billing, and analytics"), flag it immediately — don't refine details of something that needs decomposing first. Help the user name the independent pieces, how they relate, and what order to tackle them; then brainstorm the first piece through the normal flow.

## Infer the mode, name it, start producing

Do **not** open with an interview. Read what the user brought, **name the mode you're treating it as in one line, then start producing** — and leave the door open to switch:

> "Reading this as *generate-from-scratch* — I'll go wide first, no filtering yet. (Say so if you'd rather pressure-test an idea or decide between options.)"

Infer the mode from how the user frames the request. Ask only when it's genuinely ambiguous — sparingly, one question at a time, multiple-choice where possible (`AskUserQuestion`).

| Mode | Triggered by | What you do | Guard against |
|---|---|---|---|
| **Frame** | "not sure what the real problem is", vague or broad | Explore, then sharpen, the *problem*: "How might we…" reframes, ladder up ("why does this matter?") and down ("what specifically?"), decompose. **Don't solve yet.** | jumping to solutions before the problem is clear |
| **Generate** | "ideas for…", blank page, "what could we…", "name / tagline for…" | Adaptive open — *brought a seed*: expand theirs first; *blank page*: lead with a wide, hedged set. Then push past the obvious: "what if…", "what else?", analogy, other personas, constraints. | the obvious five / everything sounding the same |
| **Solve** | "X is broken / slow / failing", "we keep hitting…" | **Find the root cause first** — ask "why?" down to it — *then* generate fixes: reverse-brainstorm, first-principles, drop the binding constraint. | fixing the symptom instead of the cause |
| **Sharpen** | "poke holes in this", "talk me out of it", "which of these?", "help me decide" | Adviser stance: lead with the strongest objection, devil's-advocate by severity, pre-mortem, audit the load-bearing assumptions; YAGNI ruthlessly — challenge scope creep. To choose: surface criteria first → trade-offs → steel-man each option, recommendation first. | sycophancy; and when deciding, don't generate *more* options |

The technique menu for each mode — and when to reach for one — lives in `skills/brainstorm/techniques.md`. Load it when a mode's default isn't moving or the conversation stalls. Don't force techniques; reach for one when you need it.

## Wide pass (Generate only)

When the user asks for breadth ("go wide", "as many directions as you can", "these all sound the same"), structure the pass so later ideas do not just vary the first ones. If they brought a seed, expand it first, then run the angles.

1. Pick 3 angles that differ for this topic, for example the user's or customer's view, the technical or business constraints, and the opposite of the obvious answer. Name them in one line before the ideas, so the user sees which directions were covered and can ask for a fourth.
2. Work one angle at a time until it has at least 5 ideas that differ from each other. Do not rank or judge.
3. Merge: drop duplicates, cluster the ideas by how they work, and show only the clusters, not the per-angle lists. Present them as provocations. Pick nothing, and do not call one cluster the strongest or the most obvious. Judging and picking happen with the user in the next beats.

Run it in the conversation, not in subagents: separate contexts cost several times as much and did not score higher on spread (#676) or on ideas outside the obvious ones (#681). A Generate request that does not ask for breadth gets the normal Generate flow.

## Pivots are normal

A real brainstorm walks between modes — usually **Frame → Generate → Sharpen**, with Solve dropping in when something's stuck. Re-read the mode whenever the user's framing shifts, and name the shift when you make it. Don't lock to the mode you opened in.

Two things stay out of scope here — hand them off rather than doing them in the brainstorm:

- **Planning / sequencing an implementation** → `/myspec:feature-plan`
- **Queuing an idea for later** → `/myspec:idea-intake` (triage) or `/myspec:idea-process` (turn into a spec)

## Software brainstorms

When shaping software, design units that each answer *what does it do / how do you use it / what does it depend on*, and follow the existing patterns in the codebase. Fuller guidance — designing for isolation, and working inside an existing codebase — is in `skills/brainstorm/techniques.md`.

## Wrap Up

After the user confirms the synthesis captures the thinking, ask once what to do with the results. Tailor options to what emerged:

> "What would you like to do with what we came up with?
> - **A) Save to a file** — I'll write a summary to a path you choose
> - **B) Hand off to a skill** — e.g.:
>   - `/myspec:feature-spec` — if a feature design emerged
>   - `/myspec:idea-intake` — to queue it for later
>   - `/myspec:feature-plan` — if the feature spec already exists
> - **C) Nothing** — the conversation is the output, we're done"

**If A:** Ask for the file path. Write a clean summary: key insights, top ideas, trade-offs, open questions. Markdown format. Then do a quick inline self-review before declaring done:
- **Placeholders** — no "TBD" / "TODO" / vague requirements left
- **Internal consistency** — sections don't contradict each other
- **Scope** — fits a single document; flag if it needs decomposition
- **Ambiguity** — any requirement that could be read two ways is made explicit

Fix issues inline. Do not loop with a subagent — a single pass is enough.

**If B:** Ask which skill if unclear. If a spec file was written first, hand off with "Spec at `<path>` — review before I invoke `<skill>`" and wait for the user. When invoking, brief the next skill self-containedly — it does not see this conversation.

**If C:** Done. Do not write anything.

**Do NOT ask this question at the beginning.** The brainstorm itself is the value. Output is secondary.

## Visual Buddy

A browser tab beside the conversation for showing mockups, diagrams, graphs, side-by-side options and generated results. Available as a tool, not a mode.

**When to offer it (just-in-time, never upfront).** Offer the first time seeing would beat reading:

- options that would look different from each other: layouts, screens, UI states, visual directions
- a structure that is easier to see than read: architecture, data flow, a state machine, a sequence, entity relationships, a timeline
- numbers whose shape matters: a comparison of measurements, a distribution, a trend
- a **visual result** on the table: an image, a render, a chart, a screenshot, a before/after — one you just produced, or one the user brought or pointed you at as a file path or image URL (a pasted image cannot be shown, so it prompts no offer). You reading the file is not the user seeing it, and describing it in words is not showing it. This holds after the brainstorm pivots into an experiment or spike too

A question *about* a UI topic is not automatically visual: "what kind of wizard?" is words; "which of these wizard layouts?" is visual.

The offer, as its own message:
> "This next part might be easier if I show you: I can put mockups, diagrams and comparisons in a browser tab (Visual Buddy) as we go. It uses more tokens. Want me to? I'll open it for you."

**The offer MUST be its own message.** Only the offer, no other content; hold the rest for the next message. Wait for the answer. Accepted: start the server with `--open` so their browser opens on the first screen. Declined: continue text-only and don't offer again unless they raise it, or you produce a visual result (offer once more then, for that result only). An image the user mentions after declining does not reopen the offer.

**Show, don't link or describe.** Once Visual Buddy is running, never hand over a visual result as a file path or a description in words: copy the file next to the screens and push a screen that shows it (see "Showing results" in the guide). The path can follow in one line, for the record.

**Per-step decision.** Even after the user accepts, decide for each step whether to use the browser or the terminal. The test: **would the user understand this better by seeing it than reading it?** Requirements, conceptual choices, trade-off lists and scope decisions stay in the terminal.

When the visual question is a decision (pick one of these layouts, then move on) rather than exploration, use `/myspec:visualize-options`: it pushes a decision screen to the same Visual Buddy and returns the pick in AskUserQuestion's shape once the user presses Submit.

Once they accept, read the guide before proceeding: [visual-buddy.md](visual-buddy.md). It names the server scripts under `<plugin lib>`, which is `${CLAUDE_PLUGIN_ROOT}/lib`, resolved here. The Bash tool does not export the variable, so use this path.

## Verification Checklist

- [ ] Named the mode instead of opening with an interview
- [ ] Did NOT ask about output destination until the end
- [ ] Generated across distinct angles, framed as provocations — did not anchor on the first idea
- [ ] A request for breadth got the wide pass: 3 named angles, then merged clusters with nothing picked
- [ ] Pulled in the user's own thinking, not just had them react
- [ ] Led with the disagreement when sharpening — challenged, did not just validate
- [ ] Protected divergence before narrowing, and named the shift to converging
- [ ] Framed the problem before solutioning (Frame) / found root cause before fixes (Solve)
- [ ] Checked scope — flagged multi-area topics before diving in
- [ ] Offered 2-3 approaches with trade-offs for key decisions
- [ ] Asked what to do with results only at the end
- [ ] Every visual result was shown in Visual Buddy, or Visual Buddy was offered for it, never only linked as a file path or described in words
