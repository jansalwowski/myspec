---
name: new-feature
description: The standard path for a new feature, from spec to a merged branch
start: spec
nodes:
  - { id: spec, skill: myspec:feature-spec, args: "{feature}" }
  - { id: spec-review, skill: myspec:feature-spec-review, args: "{feature}" }
  - { id: tech-spec, skill: myspec:feature-tech-spec, args: "{feature}" }
  - { id: tech-spec-review, skill: myspec:feature-tech-spec-review, args: "{feature}" }
  - { id: approved, gate: "spec.md or tech-spec.md is still in draft. Review the docs again, update them first, or stop?", options: [review, update, stop] }
  - { id: update, skill: myspec:feature-update, args: "{feature}" }
  - { id: plan, skill: myspec:feature-plan, args: "{feature}" }
  - { id: implement, skill: myspec:feature-implement, args: "{feature}" }
  - { id: complete, skill: myspec:feature-complete, args: "{feature}" }
  - { id: done, end: "Feature complete" }
  - { id: halted, end: "Stopped: the docs are not approved" }
edges:
  - { from: spec, to: spec-review }
  - { from: spec-review, to: tech-spec, when: "spec.md is approved" }
  - { from: spec-review, to: approved, when: else }
  - { from: tech-spec, to: tech-spec-review }
  - { from: tech-spec-review, to: plan, when: "spec.md and tech-spec.md are approved" }
  - { from: tech-spec-review, to: approved, when: else }
  - { from: approved, to: spec-review, when: review, max: 3 }
  - { from: approved, to: update, when: update, max: 3 }
  - { from: approved, to: halted, when: stop }
  - { from: update, to: spec-review }
  - { from: plan, to: implement }
  - { from: implement, to: complete }
  - { from: complete, to: done }
---
The "New feature" pipeline of `rules/workflow.md`, as a playbook. Each skill keeps its own gates; the playbook only fixes the order. A review approves its doc when no Critical or High finding is open. When a doc stays in draft (an open finding, or "Add to the spec" at the tech-spec review), a gate asks whether to review it again, update it first, or stop.
