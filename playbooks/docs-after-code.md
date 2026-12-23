---
name: docs-after-code
description: The code is already changed; bring spec.md and tech-spec.md up to it, review them, and close the feature
start: update
nodes:
  - { id: update, skill: myspec:feature-update, args: "{feature}" }
  - { id: spec-review, skill: myspec:feature-spec-review, args: "{feature}" }
  - { id: tech-spec-review, skill: myspec:feature-tech-spec-review, args: "{feature}" }
  - { id: approved, gate: "A review left spec.md or tech-spec.md in draft. Update the docs again, or stop?", options: [update, stop] }
  - { id: sync, skill: myspec:feature-spec-sync, args: "{feature}" }
  - { id: complete, skill: myspec:feature-complete, args: "{feature}" }
  - { id: commit-docs, prompt: "There is no implementation-plan.md, so feature-complete cannot run. Commit spec.md, tech-spec.md and CHANGELOG.md in one commit. In develop mode, list them for the person instead, because commits are their call. In worktree mode, nothing merges the branch here: record a left note that names the branch and its worktree, so the end report shows it." }
  - { id: done, end: "Docs match the code and the feature is complete" }
  - { id: docs-done, end: "Docs match the code" }
  - { id: halted, end: "Stopped: the docs are not approved" }
edges:
  - { from: update, to: spec-review, when: "spec.md or tech-spec.md is still draft" }
  - { from: update, to: sync, when: else }
  - { from: spec-review, to: tech-spec-review }
  - { from: tech-spec-review, to: sync, when: "spec.md and tech-spec.md are approved" }
  - { from: tech-spec-review, to: approved, when: else }
  - { from: approved, to: update, when: update, max: 3 }
  - { from: approved, to: halted, when: stop }
  - { from: sync, to: complete, when: "the feature has an implementation-plan.md" }
  - { from: sync, to: commit-docs, when: else }
  - { from: complete, to: done }
  - { from: commit-docs, to: docs-done }
---
Pick this when the change is already in the code and the docs come after it. Tell `feature-update` what the code now does, not what to build. The run never plans or implements: after the reviews, `feature-spec-sync` checks the docs against the code. `feature-complete` runs only when the feature has an implementation-plan.md to archive. A review approves its doc when no Critical or High finding is open, so the gate asks again only for those.
