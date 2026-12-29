---
id: P021
type: procedural
hook: "sync main into a feature branch, orchestration over skills, playbook graph, clean merge but broken edges, new skill options and hand-offs"
polarity: positive
feature: ""
created: 2026-12-29
validated: 2026-12-29
validation_count: 1
triggers: ["merge main into feat/", "sync PR", "playbook edge", "skill hand-off changed", "new option in a skill question", "route: quick", "NEEDS FIXES"]
not_for: ["plain conflict resolution", "a branch that only adds files no other code reads"]
anchors: [{file: "skills/playbook/references/run.md", pattern: "^Three cases differ:"}]
related: ["E003"]
---

# Check main's new skill behaviour against every playbook edge before a sync PR

## Procedure (Do This)
1. List what main changed in the skills since the merge base: `git diff $(git merge-base HEAD origin/main) origin/main -- skills/*/SKILL.md skills/*/*.md`.
2. From that diff, write down each new or changed question option, hand-off ("invoke X instead", "run X with …"), prerequisite ("must exist", "approved") and verdict (NEEDS FIXES, Stop here).
3. Walk every shipped playbook (`playbooks/*.md`) and every rule in `skills/playbook/references/run.md` against that list. For each edge, ask what the run does when the new option is taken, when the prerequisite is missing, and when the verdict appears.
4. Fix all of them in one pass. Use one draft gate per doc, a recheck node before a re-review, `--no-review` on nodes that write a doc a review node follows, and a separate update node that always goes back to the reviews.
5. **Verify**: `node lib/playbook-check.mjs` on every playbook, the 4 playbook suites, then one `/code-review` round that finds nothing.

## Why This Works
A playbook calls skills by their behaviour, not by their files. Main can change that behaviour with no line in common with the branch, so the merge is clean and the graph is still broken.

## What Fails (Reference Only)
- Resolving the conflicts and relying on the code review → the v3.20.0 sync (#956) took 6 review rounds. Each round fixed one layer of edges, and that fix opened the next layer. The causes were "Add to the spec" running feature-update inside the tech-spec review, feature-quick features with no tech-spec.md, and the final review's NEEDS FIXES with "Stop here".

## Verification
- [ ] Every new option, hand-off, prerequisite and verdict in the diff has a playbook edge or a run.md rule that handles it
- [ ] The first `/code-review` round after the sync finds no edge problem
