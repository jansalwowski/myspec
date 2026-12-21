---
name: autonomous-build
description: Spec to reviewed implementation with no questions, then a presentation for the person to accept
start: build
nodes:
  - { id: build, chain: [myspec:feature-spec, myspec:feature-spec-review, myspec:feature-tech-spec, myspec:feature-tech-spec-review, myspec:feature-plan, myspec:feature-implement, myspec:feature-implement-review], args: "{feature}", autopilot: true }
  - { id: present, prompt: "Present the result to the person: what was built against the spec, how to try it (commands and the main journey), every autopilot decision, and the open questions. Keep it short." }
  - { id: verdict, gate: "How do you want to go on?", options: [accept, fix, stop] }
  - { id: fixes, prompt: "Fix what the person asked for at the presentation, one commit each, then run the tests." }
  - { id: review, skill: code-review }
  - { id: review-fixes, prompt: "Fix the review's Critical and Important findings, one commit each, then run the tests." }
  - { id: complete, skill: myspec:feature-complete, args: "{feature}" }
  - { id: done, end: "Feature complete" }
  - { id: stopped, end: "Left for the person" }
edges:
  - { from: build, to: present }
  - { from: present, to: verdict }
  - { from: verdict, to: review, when: accept }
  - { from: verdict, to: fixes, when: fix }
  - { from: verdict, to: stopped, when: stop }
  - { from: fixes, to: present, max: 3 }
  - { from: review, to: review-fixes, when: "the review has Critical or Important findings", max: 2 }
  - { from: review, to: complete, when: else }
  - { from: review-fixes, to: review }
  - { from: complete, to: done }
---
Pick this for "go fully autonomous, then show me". The build runs under autopilot (`_shared/autopilot.md`): skills take their recommended options, and the hard stops still stop (Critical findings, failed probes, push, PR, merge).
