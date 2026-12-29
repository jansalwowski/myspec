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
  - { id: spec-review, skill: myspec:feature-spec-review, args: "{feature}" }
  - { id: tech-spec, skill: myspec:feature-tech-spec, args: "{feature} --no-review" }
  - { id: tech-spec-review, skill: myspec:feature-tech-spec-review, args: "{feature}" }
  - { id: plan, skill: myspec:feature-plan, args: "{feature}" }
  - { id: implement, skill: myspec:feature-implement, args: "{feature}" }
  - { id: implement-review, skill: myspec:feature-implement-review, args: "{feature}" }
  - { id: complete, skill: myspec:feature-complete, args: "{feature}" }
  - { id: done, end: "Feature complete" }
  - { id: stopped, end: "Stopped after research" }
  - { id: halted, end: "Stopped: the docs are not approved" }
edges:
  - { from: problem, to: research }
  - { from: research, to: direction }
  - { from: direction, to: spec, when: new-feature }
  - { from: direction, to: update, when: change-feature }
  - { from: direction, to: stopped, when: stop }
  - { from: spec, to: plan }
  - { from: update, to: spec-review }
  - { from: spec-review, to: tech-spec-review, when: "spec.md is approved and tech-spec.md exists" }
  - { from: spec-review, to: tech-spec, when: "spec.md is approved" }
  - { from: spec-review, to: halted, when: else }
  - { from: tech-spec, to: tech-spec-review }
  - { from: tech-spec-review, to: plan, when: "spec.md and tech-spec.md are approved" }
  - { from: tech-spec-review, to: halted, when: else }
  - { from: plan, to: implement }
  - { from: implement, to: implement-review }
  - { from: implement-review, to: complete }
  - { from: complete, to: done }
---
Pick this when the problem is clear but the answer is not: the research decides whether a new feature or a change to an existing one follows. A change runs `feature-update` and both reviews before the plan; a feature built with `feature-quick` gets its tech-spec.md first. A doc that a review leaves in draft ends the run, so you can fix it and start `modification`. The research step's question comes from the problem statement.
