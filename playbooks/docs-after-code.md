---
name: docs-after-code
description: The code is already changed; bring spec.md and tech-spec.md up to it, review them, and close the feature
start: update
nodes:
  - { id: update, skill: myspec:feature-update, args: "{feature}" }
  - { id: spec-review, skill: myspec:feature-spec-review, args: "{feature}" }
  - { id: tech-spec, skill: myspec:feature-tech-spec, args: "{feature} --no-review" }
  - { id: tech-spec-review, skill: myspec:feature-tech-spec-review, args: "{feature}" }
  - { id: spec-draft, gate: "spec.md is still in draft. Review it again, update the docs first, or stop?", options: [review, update, stop] }
  - { id: tech-spec-draft, gate: "tech-spec.md is still in draft. Review it again, update the docs first, or stop?", options: [review, update, stop] }
  - { id: recheck, prompt: "Say which of spec.md and tech-spec.md is in draft now, from their status lines." }
  - { id: sync, skill: myspec:feature-spec-sync, args: "{feature}" }
  - { id: complete, skill: myspec:feature-complete, args: "{feature}" }
  - { id: commit-docs, prompt: "feature-complete cannot run: there is no implementation-plan.md, or its tasks are not all checked off or deferred. When such a plan exists, record a left note that names it and its open tasks. Commit spec.md, tech-spec.md and CHANGELOG.md in one commit. In develop mode, list them for the person instead, because commits are their call. In worktree mode, nothing merges the branch here: record a left note that names the branch and its worktree, so the end report shows it." }
  - { id: done, end: "Docs match the code and the feature is complete" }
  - { id: docs-done, end: "Docs match the code" }
  - { id: halted, end: "Stopped: the docs are not approved" }
edges:
  - { from: update, to: spec-review, when: "spec.md or tech-spec.md is still draft" }
  - { from: update, to: sync, when: else }
  - { from: spec-review, to: tech-spec-review, when: "spec.md is approved and tech-spec.md exists" }
  - { from: spec-review, to: tech-spec, when: "spec.md is approved" }
  - { from: spec-review, to: spec-draft, when: else }
  - { from: tech-spec, to: tech-spec-review }
  - { from: tech-spec-review, to: sync, when: "spec.md and tech-spec.md are approved" }
  - { from: tech-spec-review, to: tech-spec-draft, when: else }
  - { from: spec-draft, to: spec-review, when: review, max: 3 }
  - { from: spec-draft, to: update, when: update, max: 3 }
  - { from: spec-draft, to: halted, when: stop }
  - { from: tech-spec-draft, to: recheck, when: review, max: 3 }
  - { from: recheck, to: spec-review, when: "spec.md is in draft" }
  - { from: recheck, to: tech-spec-review, when: else }
  - { from: tech-spec-draft, to: update, when: update, max: 3 }
  - { from: tech-spec-draft, to: halted, when: stop }
  - { from: sync, to: complete, when: "the feature has an implementation-plan.md whose tasks are all checked off or deferred" }
  - { from: sync, to: commit-docs, when: else }
  - { from: complete, to: done }
  - { from: commit-docs, to: docs-done }
---
Pick this when the change is already in the code and the docs come after it. Tell `feature-update` what the code now does, not what to build. The run never plans or implements: after the reviews, `feature-spec-sync` checks the docs against the code. `feature-complete` runs only when the feature has an implementation-plan.md whose tasks are all checked off or deferred; an open plan is named in a note instead. A review approves its doc when no Critical or High finding is open, so the gate asks again only for those. A feature built with `feature-quick` has no tech-spec.md: `feature-update` updates spec.md only, and the `tech-spec` node designs the change before its review.
