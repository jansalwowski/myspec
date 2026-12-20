---
name: mockup-first
description: Requirements and mockups first, an autonomous build, then a live demo and review
start: requirements
nodes:
  - { id: requirements, skill: myspec:feature-requirements, args: "{feature}" }
  - { id: mockup, skill: myspec:feature-mockup, args: "{feature}" }
  - { id: mockups-ok, gate: "Are the mockups good enough to build from?" }
  - { id: build, chain: [myspec:feature-spec, myspec:feature-spec-review, myspec:feature-tech-spec, myspec:feature-tech-spec-review, myspec:feature-plan, myspec:feature-implement, myspec:feature-implement-review], args: "{feature}", autopilot: true }
  - { id: demo, prompt: "Start the app and walk the main journey from scenarios.md. List every difference from the spec." }
  - { id: demo-ok, gate: "Is the demo accepted?", options: [accept, fix] }
  - { id: fixes, prompt: "Fix the differences listed at the demo, one commit each." }
  - { id: review, skill: code-review }
  - { id: complete, skill: myspec:feature-complete, args: "{feature}" }
  - { id: done, end: "Merged" }
edges:
  - { from: requirements, to: mockup }
  - { from: mockup, to: mockups-ok }
  - { from: mockups-ok, to: build, when: "yes" }
  - { from: mockups-ok, to: mockup, when: "no" }
  - { from: build, to: demo }
  - { from: demo, to: demo-ok }
  - { from: demo-ok, to: review, when: accept }
  - { from: demo-ok, to: fixes, when: fix }
  - { from: fixes, to: demo, max: 3 }
  - { from: review, to: complete }
  - { from: complete, to: done }
---
Pick this when the look of the feature is unclear and the person wants to agree on screens before any spec work.
