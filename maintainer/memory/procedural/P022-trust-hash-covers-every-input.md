---
id: P022
type: procedural
hook: "trust hash, confirm before first run, prompt injection in a project file, seen check, what the person confirms"
polarity: positive
feature: ""
created: 2026-12-29
validated: 2026-12-29
validation_count: 1
triggers: ["seen", "trustedText", "confirm before running", "project playbook changed", "agent summarizes the file"]
not_for: ["a hash used only to detect that a file changed", "shipped files the plugin owns"]
anchors: [{file: "lib/playbook-state.mjs", pattern: "^function trustedText"}]
related: ["E003"]
---

# A confirmation hash covers every input the agent acts on

## Procedure (Do This)
1. Hash the whole parsed model and the body: every node field (value, args, options, title, autopilot), every edge field (from, to, when, max, on_max), the start node and the Markdown body. Leave out only fields that are purely descriptive (`description`).
2. Add a `seen` test for each hashed field: change it, and expect `not seen`. Add one test that changes a field left out and expects `seen`.
3. Show the person the file printed by a command (`cat -n <file>`), quoted whole. The quote must end at the same line number as the output. Never let the agent retell it.
4. **Verify**: `TZ=UTC bash lib/tests/playbook-state.test.sh`, and each new test fails on the old hash.

## Why This Works
The agent acts on every part of the file, not only on the nodes that look like code. A field that is not hashed can be changed after the confirmation and run with no new question. An agent's summary can leave out the line that matters.

## What Fails (Reference Only)
- Hashing only prompt and check nodes → #962 needed 4 review rounds. Each round found one more part that could change without a new question: args and edge conditions, then `max` and `on_max`, then `start` and the body. The last round found that the agent could shorten the file it showed.

## Verification
- [ ] Each hashed field has a test that fails without it
- [ ] run.md Start step 3 prints the file with a command and checks the last line number
