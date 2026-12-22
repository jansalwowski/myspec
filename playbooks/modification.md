---
name: modification
description: Change a feature that is already implemented, from updated docs to a merged branch
start: update
nodes:
  - { id: update, skill: myspec:feature-update, args: "{feature}" }
  - { id: spec-review, skill: myspec:feature-spec-review, args: "{feature}" }
  - { id: tech-spec-review, skill: myspec:feature-tech-spec-review, args: "{feature}" }
  - { id: approved, gate: "A review left spec.md or tech-spec.md in draft. Update the docs again, or stop?", options: [update, stop] }
  - { id: plan, skill: myspec:feature-plan, args: "{feature}" }
  - { id: implement, skill: myspec:feature-implement, args: "{feature}" }
  - { id: complete, skill: myspec:feature-complete, args: "{feature}" }
  - { id: done, end: "Change complete" }
  - { id: halted, end: "Stopped: the docs are not approved" }
  - { id: docs-only, prompt: "The change touched only wording, so there is nothing to plan or build. Commit the updated spec.md, tech-spec.md and CHANGELOG.md in one commit. In develop mode, list them for the person instead, because commits are their call." }
  - { id: docs-done, end: "Docs updated: nothing to build" }
edges:
  - { from: update, to: spec-review, when: "spec.md or tech-spec.md is still draft" }
  - { from: update, to: docs-only, when: "spec.md and tech-spec.md are approved and the change is wording only: no requirement or acceptance criterion changed" }
  - { from: update, to: plan, when: else }
  - { from: spec-review, to: tech-spec-review }
  - { from: tech-spec-review, to: plan, when: "spec.md and tech-spec.md are approved" }
  - { from: tech-spec-review, to: approved, when: else }
  - { from: approved, to: update, when: update }
  - { from: approved, to: halted, when: stop }
  - { from: plan, to: implement }
  - { from: implement, to: complete }
  - { from: complete, to: done }
  - { from: docs-only, to: docs-done }
---
The "Modification" pipeline of `rules/workflow.md`, as a playbook. `feature-update` sets spec.md and tech-spec.md back to draft, and `feature-plan` stops on a draft spec. So when the update left either doc in draft, the reviews run before the plan: each review approves its own doc when it passes. When a review leaves its doc in draft, a gate asks whether to update the docs again or stop. During a run, `feature-update` does not start the review itself: the review nodes do. A small update the person re-approved in `feature-update` goes straight to the plan, and a wording-only one is committed and ends the run, because `feature-plan` has nothing to plan for it. Under autopilot every update leaves the docs in draft, so the reviews always run.
