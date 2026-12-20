---
name: modification
description: Change a feature that is already implemented, from updated docs to a merged branch
start: update
nodes:
  - { id: update, skill: myspec:feature-update, args: "{feature}" }
  - { id: plan, skill: myspec:feature-plan, args: "{feature}" }
  - { id: implement, skill: myspec:feature-implement, args: "{feature}" }
  - { id: complete, skill: myspec:feature-complete, args: "{feature}" }
  - { id: done, end: "Change complete" }
edges:
  - { from: update, to: plan }
  - { from: plan, to: implement }
  - { from: implement, to: complete }
  - { from: complete, to: done }
---
The "Modification" pipeline of `rules/workflow.md`, as a playbook.
