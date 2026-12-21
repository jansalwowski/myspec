# Extract a playbook from a session

`extract [current | last | <session-id>] [name]` turns the way a piece of work went into a project playbook. Default source: `current`.

## Sources

| Source | What it gives | When |
|---|---|---|
| `current` | this conversation: every skill run, the prompts the person typed between them, where they decided | the default; the richest source |
| `last`, `<session-id>` | `<plugin lib>/playbook-extract.mjs`: the skill runs of an ended session, from `.claude/state/metrics/runs.jsonl` (written at session end) | a session that has ended. Free-form steps and decisions are not in it |

Never parse Claude Code's own transcript files: their format is internal and changes between versions.

## Steps

1. **Name.** Ask for one when none was given: lowercase letters, digits and `-`. If `${aiDir}/playbooks/{name}.md` exists, ask before replacing it.
2. **Stages.**
   - `current`: list the stages of this conversation in order. Each skill the person or you ran on the main thread is a stage. Leave out session bookkeeping (`bootstrap`, `session-*`, memory skills, `playbook` itself) and skills that ran inside a subagent or inside another skill. One exception: feature-pipeline skills that a stage handed off to before the person typed again (an autopilot run) are stages too, and step 3 folds them into a chain. Each piece of work between skills that the person asked for (a demo, a round of fixes) is a `prompt` stage, in their words.
   - `last` or a session id: run `node "<plugin lib>/playbook-extract.mjs" sessions` to show recent sessions when the person has not picked one, then `node "<plugin lib>/playbook-extract.mjs" draft <session> --name <name>` as a command of its own. It prints a draft playbook with its rules applied (chains, loops, a hint where a gate may belong). Exit 2 with "does not exist yet": no session has ended here yet, so use `current`. Exit 1 with "no stages": the session ran only bookkeeping skills.
3. **Generalize.** Turn the stages into a playbook in the format of [format.md](format.md):
   - Replace the feature's name with `args: "{feature}"`; drop file paths and issue numbers.
   - Where the person decided what came next (approved, asked for changes, picked between options), add a `gate` with their choices as `options`.
   - A stage that repeated with another in between (demo, fix, demo) is a loop: put a gate at its end, or `max:` on the edge back, from how often it ran plus one.
   - Feature-pipeline skills that ran one after another with no input from the person become one `chain` with `autopilot: true`.
   - Keep `prompt` text in the person's words.
4. **Show** the draft as `show` does (ASCII in the terminal) and list what you generalized, one line each. Ask for changes until the person accepts it.
5. **Write** `${aiDir}/playbooks/{name}.md` and run `check`. Fix every finding before you report the playbook as done.
