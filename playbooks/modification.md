---
name: modification
description: Change a feature that is already implemented, from updated docs to a merged branch (a wording-only change ends at its committed docs)
start: intake
nodes:
  - { id: intake, prompt: "Restate the change the person asked for in 1 to 3 sentences. Do not ask a question here." }
  - { id: brainstorm, skill: myspec:brainstorm }
  - { id: update, skill: myspec:feature-update, args: "{feature}" }
  - { id: reupdate, title: update again, skill: myspec:feature-update, args: "{feature}" }
  - { id: spec-review, skill: myspec:feature-spec-review, args: "{feature}" }
  - { id: tech-spec, skill: myspec:feature-tech-spec, args: "{feature} --no-review" }
  - { id: tech-spec-review, skill: myspec:feature-tech-spec-review, args: "{feature}" }
  - { id: spec-draft, gate: "spec.md is still in draft. Review it again, update the docs first, or stop?", options: [review, update, stop] }
  - { id: tech-spec-draft, gate: "tech-spec.md is still in draft. Review it again, update the docs first, or stop?", options: [review, update, stop] }
  - { id: recheck, prompt: "Say which of spec.md and tech-spec.md is in draft now, from their status lines." }
  - { id: plan, skill: myspec:feature-plan, args: "{feature}" }
  - { id: implement, skill: myspec:feature-implement, args: "{feature}" }
  - { id: complete, skill: myspec:feature-complete, args: "{feature}" }
  - { id: done, end: "Change complete" }
  - { id: halted, end: "Stopped: the docs are not approved" }
  - { id: docs-only, prompt: "The change touched only wording, so there is nothing to plan or build. Commit the updated spec.md, tech-spec.md and CHANGELOG.md in one commit. In develop mode, list them for the person instead, because commits are their call. In worktree mode, nothing merges the branch here: record a left note that names the branch and its worktree, so the end report shows it. If the person cancelled the update, nothing changed: say so and commit nothing." }
  - { id: docs-done, end: "Docs updated: nothing to build" }
edges:
  - { from: intake, to: brainstorm, when: "the person asked to brainstorm first" }
  - { from: intake, to: update, when: else }
  - { from: brainstorm, to: update }
  - { from: update, to: spec-review, when: "spec.md or tech-spec.md is still draft" }
  - { from: update, to: docs-only, when: else }
  - { from: spec-review, to: tech-spec-review, when: "spec.md is approved and tech-spec.md exists" }
  - { from: spec-review, to: tech-spec, when: "spec.md is approved" }
  - { from: spec-review, to: spec-draft, when: else }
  - { from: tech-spec, to: tech-spec-review }
  - { from: tech-spec-review, to: plan, when: "spec.md and tech-spec.md are approved" }
  - { from: tech-spec-review, to: tech-spec-draft, when: else }
  - { from: spec-draft, to: spec-review, when: review, max: 3 }
  - { from: spec-draft, to: reupdate, when: update, max: 3 }
  - { from: spec-draft, to: halted, when: stop }
  - { from: tech-spec-draft, to: recheck, when: review, max: 3 }
  - { from: recheck, to: spec-review, when: "spec.md is in draft" }
  - { from: recheck, to: tech-spec-review, when: else }
  - { from: tech-spec-draft, to: reupdate, when: update, max: 3 }
  - { from: reupdate, to: spec-review }
  - { from: tech-spec-draft, to: halted, when: stop }
  - { from: plan, to: implement }
  - { from: implement, to: complete }
  - { from: complete, to: done }
  - { from: docs-only, to: docs-done }
---
The "Modification" pipeline of `rules/workflow.md`, as a playbook. When the person asks to brainstorm first ("brainstorm first", "explore it first"), `brainstorm` runs before the update; otherwise the run goes straight to `feature-update`. `feature-update` sets spec.md and tech-spec.md back to draft, and `feature-plan` stops on a draft spec. So when the update left either doc in draft, the reviews run before the plan: each review approves its own doc when it passes. When a review leaves its doc in draft, a gate asks whether to review the docs again, update them first, or stop. An update from that gate always goes back to the reviews, so it never ends the run before the first change is built. During a run, `feature-update` does not start the review itself: the review nodes do. `feature-update` re-approves only a wording-only update, and such an update needs no plan: the run commits the docs and ends. The plan comes only after the reviews approved a change to requirements or design. Under autopilot every update leaves the docs in draft, so the reviews always run. A feature built with `feature-quick` has no tech-spec.md: `feature-update` updates spec.md only, and the `tech-spec` node designs the change before its review.
