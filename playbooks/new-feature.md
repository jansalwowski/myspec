---
name: new-feature
description: The standard path for a new feature, from spec to a merged branch
start: spec
nodes:
  - { id: spec, skill: myspec:feature-spec, args: "{feature}" }
  - { id: spec-review, skill: myspec:feature-spec-review, args: "{feature}" }
  - { id: tech-spec, skill: myspec:feature-tech-spec, args: "{feature}" }
  - { id: tech-spec-review, skill: myspec:feature-tech-spec-review, args: "{feature}" }
  - { id: plan, skill: myspec:feature-plan, args: "{feature}" }
  - { id: implement, skill: myspec:feature-implement, args: "{feature}" }
  - { id: complete, skill: myspec:feature-complete, args: "{feature}" }
  - { id: done, end: "Feature complete" }
edges:
  - { from: spec, to: spec-review }
  - { from: spec-review, to: tech-spec }
  - { from: tech-spec, to: tech-spec-review }
  - { from: tech-spec-review, to: plan }
  - { from: plan, to: implement }
  - { from: implement, to: complete }
  - { from: complete, to: done }
---
The "New feature" pipeline of `rules/workflow.md`, as a playbook. Each skill keeps its own gates; the playbook only fixes the order.
