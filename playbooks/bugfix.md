---
name: bugfix
description: Fix a bug with a regression test and a code review, and update the feature docs only when the fix changes what they say
start: reproduce
nodes:
  - { id: reproduce, prompt: "Write a test that fails because of the bug, run it, and show that it fails. When no test can show the bug, say why and write the steps to check it by hand." }
  - { id: cause, skill: myspec:root-cause-debugging }
  - { id: fix, prompt: "Fix the cause with the smallest change, then run the project's tests and show the counts." }
  - { id: review, skill: code-review }
  - { id: review-fixes, prompt: "Fix the review's Critical and Important findings, one commit each, then run the tests." }
  - { id: docs-check, prompt: "Find the feature this bug belongs to in the feature manifest. Compare the fix with its spec.md and tech-spec.md, and say whether the fix changes a requirement, an acceptance criterion or a design decision they state. Quote the line. A fix that restores what the docs already say changes nothing. No feature docs for this code: say so." }
  - { id: update, skill: myspec:feature-update, args: "{feature}" }
  - { id: spec-review, skill: myspec:feature-spec-review, args: "{feature}" }
  - { id: tech-spec-review, skill: myspec:feature-tech-spec-review, args: "{feature}" }
  - { id: fixed, end: "Bug fixed: the docs needed no change" }
  - { id: synced, end: "Bug fixed and the docs updated" }
  - { id: draft, end: "Bug fixed: the updated docs are still in draft" }
edges:
  - { from: reproduce, to: cause }
  - { from: cause, to: fix }
  - { from: fix, to: review, when: "the project's tests pass" }
  - { from: fix, to: cause, when: else, max: 2 }
  - { from: review, to: review-fixes, when: "the review has Critical or Important findings", max: 2 }
  - { from: review, to: docs-check, when: else }
  - { from: review-fixes, to: review }
  - { from: docs-check, to: update, when: "the fix changes a line of spec.md or tech-spec.md" }
  - { from: docs-check, to: fixed, when: else }
  - { from: update, to: spec-review, when: "spec.md or tech-spec.md is still draft" }
  - { from: update, to: synced, when: else }
  - { from: spec-review, to: tech-spec-review }
  - { from: tech-spec-review, to: synced, when: "spec.md and tech-spec.md are approved" }
  - { from: tech-spec-review, to: draft, when: else }
---
Pick this for a bug, small or large. Most fixes restore what the docs already say: the run ends after the review and touches no doc. Only a fix that changes a requirement, an acceptance criterion or a design decision runs `feature-update` and both reviews. A review approves its doc when no Critical or High finding is open. Start it with the feature the bug belongs to (`/myspec:playbook run bugfix <feature>`).
