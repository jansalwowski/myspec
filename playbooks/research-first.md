---
name: research-first
description: Start from a problem, research it, then build a new feature or change an existing one
start: problem
nodes:
  - { id: problem, prompt: "Write the problem in 3 to 5 sentences: who has it, what happens today, and what a good outcome looks like. Ask the person to confirm it." }
  - { id: research, skill: myspec:research }
  - { id: direction, gate: "What should happen with the findings?", options: [new-feature, change-feature, stop] }
  - { id: spec, chain: [myspec:feature-spec, myspec:feature-spec-review, myspec:feature-tech-spec, myspec:feature-tech-spec-review], args: "{feature}" }
  - { id: update, skill: myspec:feature-update, args: "{feature}" }
  - { id: plan, skill: myspec:feature-plan, args: "{feature}" }
  - { id: implement, skill: myspec:feature-implement, args: "{feature}" }
  - { id: implement-review, skill: myspec:feature-implement-review, args: "{feature}" }
  - { id: complete, skill: myspec:feature-complete, args: "{feature}" }
  - { id: done, end: "Feature complete" }
  - { id: stopped, end: "Stopped after research" }
edges:
  - { from: problem, to: research }
  - { from: research, to: direction }
  - { from: direction, to: spec, when: new-feature }
  - { from: direction, to: update, when: change-feature }
  - { from: direction, to: stopped, when: stop }
  - { from: spec, to: plan }
  - { from: update, to: plan }
  - { from: plan, to: implement }
  - { from: implement, to: implement-review }
  - { from: implement-review, to: complete }
  - { from: complete, to: done }
---
Pick this when the problem is clear but the answer is not: the research decides whether a new feature or a change to an existing one follows. The research step's question comes from the problem statement.
