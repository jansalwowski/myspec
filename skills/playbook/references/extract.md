# Extract a playbook from a session

`extract [current | last | <session-id> ...] [name]` turns the way a piece of work went into a project playbook. Default source: `current`. One session is one example and overfits easily: when the person has done the same kind of work in other ended sessions, offer to add them.

## Sources

| Source | What it gives | When |
|---|---|---|
| `current` | this conversation: every skill run, the prompts the person typed between them, where they decided | the default; the richest source |
| `last`, `<session-id>` | `<plugin lib>/playbook-extract.mjs`: the skill runs of an ended session, from `.claude/state/metrics/runs.jsonl` (written at session end). `last` is the newest session with stages; stderr says how many newer ones it passed over | a session that has ended. Free-form steps and decisions are not in it. When the session ran a playbook, the skills its nodes invoked are stages, and its run file (`.claude/state/playbooks/<run-id>.json`, `show <run-id>`) has the prompts, gate answers, loops and notes: read it too |
| several session ids | the same, aligned: stages in the same order become one node, and stages seen in only some sessions are flagged | the person did the same kind of work more than once |

Never parse Claude Code's own transcript files: their format is internal and changes between versions.

## Steps

1. **Name.** Ask for one when none was given: lowercase letters, digits and `-`. If `${aiDir}/playbooks/{name}.md` exists, ask before replacing it.
2. **Stages.**
   - `current`: list the stages of this conversation in order. Each skill the person or you ran on the main thread is a stage. Leave out session bookkeeping (`bootstrap`, `session-*`, memory skills, `playbook` itself), skills only the person can start (`init`, `update`, any skill with `disable-model-invocation: true`), and skills that ran inside a subagent or inside another skill. One exception: feature-pipeline skills that a stage handed off to before the person typed again (an autopilot run) are stages too, and step 3 folds them into a chain. Each piece of work between skills that the person asked for (a demo, a round of fixes) is a `prompt` stage, in their words.
   - `last` or session ids: run `node "<plugin lib>/playbook-extract.mjs" sessions` to show recent sessions when the person has not picked any (`completed` marks a session that ran `feature-complete`), then `node "<plugin lib>/playbook-extract.mjs" draft <session> [<session> ...] --name <name>` as a command of its own. It prints a draft playbook to stdout (keep it in your reply until step 5; write no draft files) with its rules applied (chains, loops, a hint where a gate may belong), and its body explains each node under "How each node was drafted". With several sessions it uses only those that ran `feature-complete`, says on stderr which it left out, and exits 1 when none did. A playbook run resumed in a later session counts as one session: stderr names the sessions it `joined`. Whenever it leaves out a session the person named, say which one and why, and add `--any` only after the person asks for it. Exit 2 with "does not exist yet": no session has ended here yet, so use `current`. Exit 1 with "no stages": the session ran only bookkeeping skills, or skills only the person can start (`init`, `update`), which cannot be nodes.
3. **Generalize.** Turn the stages into a playbook in the format of [format.md](format.md). A script draft has already applied the rules below for nodes, chains and `autopilot`, from the metrics: keep its nodes and its `autopilot` settings. To change one, name the change and your reason in step 4, and apply it only when the person agrees.
   - Replace the feature's name with `args: "{feature}"`; drop file paths and issue numbers. List every value you made generic (a feature name, an issue number, a branch, a path) and ask the person to confirm each one in one question.
   - Grade each decision the person made. One where they took the recommended option every time, or said nothing, is a candidate for `autopilot: true` on that node, not a gate. One where they changed the plan, rejected something or picked between options is a `gate` with their choices as `options`. A push, merge or deploy stays a decision for the person, always.
   - A stage flagged "seen in k of n sessions" is optional work: keep it, put a gate before it, or remove it, as the person says.
   - A step that can be checked by a command (tests pass, a build works) is a `check` node, and a loop that ended when it passed ends on that check.
   - A stage that repeated with another in between (demo, fix, demo) is a loop: put a gate at its end, or `max:` on the edge back, from how often it ran plus one.
   - Feature-pipeline skills that ran one after another with no input from the person become one `chain` with `autopilot: true`.
   - Keep `prompt` text in the person's words.
4. **Show** the draft as `show` does (ASCII in the terminal) and list what you generalized, one line each, with the reason from the session (for example "loop: code-review ran 3 times"). For a draft from one session, say it rests on one example. Ask for changes until the person accepts it. Ask whether they accept the draft in a message of its own, not with other questions. Only a clear yes to that question is acceptance: an answer about the sources, a name or a generic value is not. Until then, write no file.
5. **Write** `${aiDir}/playbooks/{name}.md` and run `check`. Keep the "How each node was drafted" section in the body only if the person wants it. Fix every finding before you report the playbook as done.
