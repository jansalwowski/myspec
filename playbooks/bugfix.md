---
name: bugfix
description: Fix a bug with a regression test and a code review, and update the feature docs only when the fix changes what they say
start: reproduce
nodes:
  - { id: reproduce, prompt: "Write a test that fails because of the bug, run it, and show that it fails. When no test can show the bug, say why and write the steps to check it by hand." }
  - { id: cause, skill: myspec:root-cause-debugging }
  - { id: fix, prompt: "Fix the cause with the smallest change, then run the project's tests and show the counts. When they pass, commit the fix with its test in one commit. In develop mode, list the files for the person instead, because commits are their call." }
  - { id: review, skill: code-review }
  - { id: review-fixes, prompt: "Fix the review's Critical and Important findings, one commit each, then run the tests." }
  - { id: docs-check, prompt: "Find the feature this bug belongs to in the feature manifest. Compare the fix with its spec.md and tech-spec.md, and say whether the fix changes a requirement, an acceptance criterion or a design decision they state. Quote the line. A fix that restores what the docs already say changes nothing." }
  - { id: update, skill: myspec:feature-update, args: "{feature}" }
  - { id: spec-review, skill: myspec:feature-spec-review, args: "{feature}" }
  - { id: tech-spec, skill: myspec:feature-tech-spec, args: "{feature} --no-review" }
  - { id: tech-spec-review, skill: myspec:feature-tech-spec-review, args: "{feature}" }
  - { id: wrap-up, prompt: "Commit the changed spec.md, tech-spec.md and CHANGELOG.md, if any, in one commit. In develop mode, list them for the person instead, because commits are their call. In worktree mode, nothing merges the branch here: record a left note that names the branch and its worktree, so the end report shows it." }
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
  - { from: docs-check, to: wrap-up, when: else }
  - { from: update, to: spec-review, when: "spec.md or tech-spec.md is still draft" }
  - { from: update, to: wrap-up, when: else }
  - { from: spec-review, to: tech-spec-review, when: "spec.md is approved and tech-spec.md exists" }
  - { from: spec-review, to: tech-spec, when: "spec.md is approved" }
  - { from: spec-review, to: wrap-up, when: else }
  - { from: tech-spec, to: tech-spec-review }
  - { from: tech-spec-review, to: wrap-up }
  - { from: wrap-up, to: fixed, when: "the run changed no doc" }
  - { from: wrap-up, to: draft, when: "spec.md or tech-spec.md is still draft" }
  - { from: wrap-up, to: synced, when: else }
---
Pick this for a bug, small or large. Most fixes restore what the docs already say: the run ends after the review and touches no doc. Only a fix that changes a requirement, an acceptance criterion or a design decision runs `feature-update` and both reviews. A review approves its doc when no Critical or High finding is open. Start it with the feature the bug belongs to (`/myspec:playbook run bugfix <feature>`). A bug in code that no feature owns needs no playbook: fix it on the bug-fix route of `rules/workflow.md`. A feature built with `feature-quick` has no tech-spec.md: `feature-update` updates spec.md only, and the `tech-spec` node designs the change before its review.
