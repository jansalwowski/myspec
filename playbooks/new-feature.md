---
name: new-feature
description: The standard path for a new feature, from spec to a merged branch
start: spec
nodes:
  - { id: spec, skill: myspec:feature-spec, args: "{feature} --no-review" }
  - { id: spec-review, skill: myspec:feature-spec-review, args: "{feature}" }
  - { id: tech-spec, skill: myspec:feature-tech-spec, args: "{feature} --no-review" }
  - { id: tech-spec-review, skill: myspec:feature-tech-spec-review, args: "{feature}" }
  - { id: spec-draft, gate: "spec.md is still in draft. Review it again, or stop?", options: [review, stop] }
  - { id: tech-spec-draft, gate: "tech-spec.md is still in draft. Review it again, update the docs first, or stop?", options: [review, update, stop] }
  - { id: recheck, prompt: "Say which of spec.md and tech-spec.md is in draft now, from their status lines." }
  - { id: update, skill: myspec:feature-update, args: "{feature}" }
  - { id: plan, skill: myspec:feature-plan, args: "{feature}" }
  - { id: implement, skill: myspec:feature-implement, args: "{feature}" }
  - { id: complete, skill: myspec:feature-complete, args: "{feature}" }
  - { id: done, end: "Feature complete" }
  - { id: halted, end: "Stopped: the docs are not approved" }
edges:
  - { from: spec, to: spec-review }
  - { from: spec-review, to: tech-spec-review, when: "spec.md is approved and tech-spec.md exists" }
  - { from: spec-review, to: tech-spec, when: "spec.md is approved" }
  - { from: spec-review, to: spec-draft, when: else }
  - { from: tech-spec, to: tech-spec-review }
  - { from: tech-spec-review, to: plan, when: "spec.md and tech-spec.md are approved" }
  - { from: tech-spec-review, to: tech-spec-draft, when: else }
  - { from: spec-draft, to: spec-review, when: review, max: 3 }
  - { from: spec-draft, to: halted, when: stop }
  - { from: tech-spec-draft, to: recheck, when: review, max: 3 }
  - { from: recheck, to: spec-review, when: "spec.md is in draft" }
  - { from: recheck, to: tech-spec-review, when: else }
  - { from: tech-spec-draft, to: update, when: update, max: 3 }
  - { from: tech-spec-draft, to: halted, when: stop }
  - { from: update, to: spec-review }
  - { from: plan, to: implement }
  - { from: implement, to: complete }
  - { from: complete, to: done }
---
The "New feature" pipeline of `rules/workflow.md`, as a playbook. Each skill keeps its own gates; the playbook only fixes the order. The review nodes run the reviews, so `feature-spec` and `feature-tech-spec` get `--no-review`. A review approves its doc when no Critical or High finding is open. When a doc stays in draft (an open finding, or "Add to the spec" at the tech-spec review), a gate asks whether to review it again or stop. For a draft tech-spec it also offers `feature-update`; then spec.md is reviewed again, and the existing tech-spec goes straight to its review.
