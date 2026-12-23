---
name: feature-quick
description: "Use when a medium change should be built now: one capability, a few open decisions, low risk. Do NOT use for small changes, or large features (feature-spec)."
tags: [feature, specification, implementation, workflow]
---

# Feature Quick

Questions, a one-page spec, one yes, then tests and code in this session. No tech-spec, no plan, no subagents.

**Announce at start:** "Medium change: a few questions, a one-page spec, then the code." Say in the same line that the user can ask for the full pipeline instead.

**Autopilot:** when the user opted in, answer the gates per [`_shared/autopilot.md`](../_shared/autopilot.md).

## When it applies

All of these hold. When one does not or you are unsure, say which, and start the full pipeline per `.claude/rules/workflow.md`.

- One capability, and this session can finish it.
- No change to login, permissions or payments.
- An API that others use only gains an optional field or parameter on an endpoint that exists, and every existing call works as before. A new or removed endpoint, or a change that an existing caller can notice, takes the full pipeline.
- A schema change only adds something. No stored data is changed or deleted.

## Workflow

1. **Read** the code that the request touches, its tests, `${aiDir}/features/index.yaml`, and the feature's documents when it has some. When it has an `implementation-plan.md`, a plan is still active: say so and invoke `/myspec:feature-update` instead.

2. **Find the open decisions.** Walk the request through each case below and note where two sensible builds would differ in what the user sees or can do:
   - each word in the request that has two readings
   - empty, invalid, smallest and largest input, in each form it can be typed
   - time: which day or moment counts, whether a boundary is included, which time zone
   - data that exists already, and every state an item can be in
   - the same action repeated, or done to an item that has it already
   - order and format of the output, and where it goes: a screen, a file, another program

3. **Ask** the decisions that the user would want to make, in one `AskUserQuestion` call: at most 4 questions, each with a recommended option first. Use a second call only when more than 4 really need the user. Decide the rest yourself and list them in step 5. In the main checkout, on any branch, unless this session has answered it already, one of the questions is where to work: header "Isolation", options "develop" (edit this checkout) and "Worktree" (a linked worktree, PR at the end).

4. **Write the spec**, at most about 50 lines: `${aiDir}/features/{feature}/spec.md` in the format of [`_shared/spec-template.md`](../_shared/spec-template.md#specmd), `status: draft`. Every decision is a requirement, yours included. Each acceptance criterion is something a test can check. An option you leave out that users would notice goes to Out of Scope.
   - **No `spec.md`, or one that is still a `draft`:** write or complete the file now. A brief (`stage: brief`) gets every section of the template and loses `stage`. Also write `dependencies.md` from the same template when it is missing, and the entry in `${aiDir}/features/index.yaml` with `name`, `title`, `status: draft`, `phase: 1`, `priority` and `depends-on: [{the features in dependencies.md}]`.
   - **An `approved` spec:** only draft the edits here, and write them after the yes. Change only the lines that the request alters, use the next free IDs, and raise `spec_version`. When there is a `tech-spec.md`, also the lines in it that become wrong and its `based_on_spec_version`.
   - No `tech-spec.md`: add `route: quick` to the spec's frontmatter, so that no check asks for one.
   - After "Worktree", nothing is written in the main checkout: create the worktree first, per `${aiDir}/work-isolation.md`, and write there. After "develop", the first blocked write names the command that records the answer. Do not ask again.

5. **Get one yes.** The user has not seen the spec, so the question itself carries it, in the user's words and without IDs. Never ask for the yes without these three parts:
   ```
   question: "It will: {what it does, one short line each}
              I decided: {each decision nobody asked about, one short line each}
              Left out: {each option users would notice, or "nothing"}
              Build it like this?"
   header:   "Build"
   options:
     - "Yes, build it (Recommended)" → write drafted edits, set the spec to `status: approved` and the manifest entry to `in-progress`, continue
     - "Change something"            → edit the spec or the draft, show only what changed, ask again
     - "Stop here"                   → a new spec stays a draft, drafted edits are dropped, end the run
   ```
   The yes is the instruction that the Code Generation Policy asks for.

6. **Build it in this session**, tests first: one failing test per acceptance criterion, then the code that makes it pass. Follow the patterns of the code around it.

7. **When it grows** past [When it applies](#when-it-applies), stop and say what grew. Offer the full pipeline. When the user accepts, keep the work where it is: after "develop", leave it uncommitted in the main checkout, where the next stage builds on it; in a worktree, commit it there. Tell the next stage what you learned and which code exists, to review and not rewrite. The next stage:
   - There is a `tech-spec.md`: `/myspec:feature-update`, with what grew as the change.
   - There is none: write what grew into spec.md as requirements and acceptance criteria, set it back to `status: draft`, then `/myspec:feature-spec-review`. The reviewer sees only the files.

8. **Check.** Run the checks in `.claude/verification.json`. Then use the result once the way the user will, on a copy of realistic data: each acceptance criterion, and the cases from step 2. Fix what fails. Tick each criterion that holds.

9. **Close.** Set the manifest entry to `complete` and add a row to the feature's `CHANGELOG.md`. After "develop", leave everything uncommitted and say so. In a worktree, commit there and offer the PR, per `${aiDir}/work-isolation.md`.

10. **Report**, short: what works now with an example of its use, every decision made after the yes, and what is left out.

## Verification Checklist

- [ ] Every condition under "When it applies" held at the start and at the end
- [ ] Decisions that users would notice were asked, or named in the question that got the yes
- [ ] One approval, before the first line of code and before any edit to an approved spec
- [ ] Each acceptance criterion has a test that failed first, and is ticked
- [ ] The result was used once by hand, on a copy of the data
- [ ] The report names every decision made after the yes and every option left out

## Integration

**Called by:** the "Medium change" route in `.claude/rules/workflow.md`
**Next** [OPTIONAL]: `/myspec:feature-spec-review` or `/myspec:feature-update` when the change grows into the full pipeline (step 7)
