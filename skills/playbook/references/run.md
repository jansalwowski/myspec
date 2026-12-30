# Run a playbook

`run <name> [feature] [--autopilot] [--pr]` walks a playbook node by node. Check [who may start a run](../SKILL.md#who-may-start-a-run) first. `resume [run-id]` continues one. `stop <run-id>` ends one. `<plugin lib>/playbook-state.mjs` keeps the run state, so a new session can continue where the last one stopped. Run every state command as a command of its own, with nothing chained before or after it.

## Start

1. Resolve the playbook as in SKILL.md. Run `check` on it; with findings, stop and show them.
2. When a node's `args` contains `{feature}` and the person named no feature, ask which one (a directory under `${aiDir}/features/`, or a new name for a new feature).
3. Before the first run of a project playbook (run `seen <playbook file>` as a command of its own: anything but `seen <run-id>` means the person has not confirmed this text yet, so ask), print it with `cat -n <playbook file>` as a command of its own, and quote that output whole in a code block in the message that asks: the start node, every node with its args and `autopilot`, every edge with its condition and loop limit, and the Markdown body. Its last line number must match the output: never summarize or shorten it. Then ask once whether to go on: a prompt node does whatever its text says, a check node runs its command, args reach the skill, and `autopilot: true` answers its questions.
4. Start the run:

   ```bash
   node "<plugin lib>/playbook-state.mjs" start "<file>" --feature <feature> [--autopilot] [--pr]
   ```

   It prints `{ run, status, playbook, feature, pr, node }`. Keep the run id. Before the first node starts, print `Playbook <name> started (run <id>). Next: <node id>.` as a line of its own.
5. Autopilot needs the person's request in this session (`_shared/autopilot.md`). `--autopilot` on `run` is that request. A playbook whose nodes set `autopilot: true` is not: before the first such node, name those nodes and ask once whether to run them under autopilot. On a no, invoke their skills without `--autopilot`. When it turns on, print the announcement of `_shared/autopilot.md` with its meaning, in the same reply as the start line and before the first node, and print every `Autopilot: …` line as the decision is made, not only in the run file.

## Pull requests

`--pr` is the person's approval to push the run's feature branch and open one pull request for it. Words such as "open a PR when done" are not: say in the start message that only `--pr` approves it, and that the run will ask. The approval covers no merge, no push to the default branch, no force push and no deploy. It lasts for the run, also after a resume, until the person takes it back.

When the printed `pr` is true:

- The printed `args` of `feature-complete` already end in `--pr`. That skill then opens the pull request without asking.
- A prompt node that says to record a `left` note for the branch it leaves behind: when the branch is not the default one, its work is committed and an `origin` remote exists, push it (`git push -u origin <branch>`), open the pull request with `gh pr create`, and record the link as an `evidence` note in place of the `left` note. When a doc of the run is still in draft or a check fails, keep the `left` note and open nothing.
- A run that ends with no pull request gets a `left` note that says why. Never open one at an `end` node.

When it is false, a push and a pull request stop and ask, as in `_shared/autopilot.md`.

## The loop

Repeat until the printed `status` is `done`, or the person stops the run:

1. Do the printed `node`:

   | Kind | Do |
   |---|---|
   | `skill` | Invoke the skill with the Skill tool and the printed `args`. When `autopilot` is true and the person agreed to it in this session (Start, step 5; Resume, step 3), add `--autopilot` to the arguments |
   | `chain` | Invoke the printed `skill` the same way. When it ends and `step` is below `steps - 1`, run `step <run-id> --result "<one line>"` and invoke the next printed `skill`. After the last skill, go to step 2. Invoke every skill of the chain, even one an earlier skill already ran: never skip a step. When the next skill is this one's review (`feature-spec` then `feature-spec-review`, `feature-tech-spec` then `feature-tech-spec-review`), add `--no-review` to this one's arguments, so the review runs once |
   | `prompt` | Do what the `value` says, as one step, and show its result in your reply before you record it. A prompt that presents something to the person (`present`) is never recorded without printing it, and its result is repeated in full in the message that ends the turn ([What the person sees](#what-the-person-sees)) |
   | `gate` | Run `ask <run-id>` as a command of its own, then ask the `value` with one `AskUserQuestion`, the `options` as its options, none marked `(Recommended)`, and wait. Only the answer the person gives to this question counts: a message from before it ("then go on") never answers a gate, and neither does autopilot. Without `AskUserQuestion` (headless), end your turn with the question and its options |
   | `check` | Run the `value` with Bash exactly as written, as a command of its own (so the person's permission rules match it). Exit 0 → `pass`, any other exit → `fail`. When the tool shows no exit code, run it once more followed by `; echo "exit: $?"` and read the code from that line. Do not fix anything here: the edges decide what comes next |
   | `end` | Report, as below |

2. Pick the edge. One edge in `edges`: take it. A gate: the person's answer is the `when`. A check: `pass` or `fail`, from the exit code. Another node with several edges: read each `when` as a condition about what the node just produced, take the first that holds, else the `else` edge, and print `Playbook: <node> → <to> (<when>): <why>`.
3. Record it:

   ```bash
   node "<plugin lib>/playbook-state.mjs" next <run-id> --result "<one line: what the node produced>" [--when "<the edge's when, exactly>"]
   ```

   For a check, the result is `exit <code>: <line>` (never an `exit:` line you added), where the line is a test runner's count from its own output: on exit 0 the last line that says `pass`, on any other exit the last line that says `fail`, else its last line.

4. Read the printed node and go back to step 1. When the printed `status` is `stopped`, a loop reached its `max` with `on_max: stop`: report as in End.

When a node finds a problem that no edge out of it covers (a review finding, a failing command in a prompt node), do not start fix rounds of your own outside the graph: record a `left` note and go on, or ask the person when the problem blocks the next node.

## Notes for the end report

Record each one before the `next` that leaves its node, as a command of its own: `node "<plugin lib>/playbook-state.mjs" note <run-id> --kind <kind> --text "<one line>"`. A note goes on the run's current node. For a node the run has already left, add `--node <id>`. When the run later does what a `left` note asked (the merge ran after all), run `note <run-id> --settle <n>`, with `n` the note's place in `show`'s `notes`, counted from 1.

| Kind | When |
|---|---|
| `autopilot` | each time autopilot answers a question for the person (the `Autopilot: …` line): `<question> → <answer>` |
| `skipped` | a step the node did not do, and why: a deferred task, an optional pass, a skill's own hand-off the playbook replaced |
| `evidence` | what shows the node worked: a test run with its counts, a review verdict, a PR or commit link |
| `left` | what the person still has to do: a push, a merge, a deploy, an answer the run could not give |

## What the person sees

Text written between tool calls may never reach the person: a headless run shows only the message that ends the turn, and the agent may shorten such text. So the message that ends each turn (the one with a gate question, a skill's question, or the end report) repeats everything this file told you to print since the turn began: the start line, the autopilot announcement, each `Autopilot: …` line, each `Playbook: <node> → <to>` line of step 2, and each prompt node's result in full. Never point at text "above" that is not in that message.

## A skill's own next step

While a run is active, the playbook decides what comes next. Offer a skill's questions with its own options, in its own words: never rename, merge or add options during a run. "Stop here" ends only the skill, and the run goes on; the person must be able to tell it from stopping the run. When a skill ends with a next-step or hand-off choice (`feature-plan`'s hand-off to `feature-implement`, `feature-implement`'s completion menu), do not take it: go to step 2 of the loop. When one option joins approval and the next step ("Approve, then …", "Re-approve, then …", `feature-update`'s "Apply and continue implementing"), take the one that stops ("Approve and stop here", "Re-approve and stop here", "Apply and stop"), autopilot or not. When you ask the person such a question, mark that option `(Recommended)` in place of the skill's mark, and say that the run decides the next stage. One exception: when `feature-implement` called `feature-update` for a scope change inside an `implement` node, take "Apply and continue implementing", and after "Cancel" let it go back to `feature-implement` too, because that node is not done until its plan is. Record the node only when `feature-implement` ends. A skill that starts the next one without asking (`feature-update` starting `feature-spec-review` after a substantive update) is a hand-off too: do not start it, the playbook's next node runs it. A skill's other gates are its own; answer them as usual, or through autopilot when the node has it on.

Three cases differ:

- An answer that makes a skill run another one as part of its own work is the person's choice, not a hand-off: let it run inside the node. `feature-tech-spec-review`'s "Add to the spec" runs `feature-update`, and the tech-spec stays draft, so the edges after the review see a draft doc. During a run, `feature-update` never hands off to `feature-quick`: on a `route: quick` feature it takes the spec.md-only path, and the playbook's `tech-spec` node designs the change.
- In a chain, when a review leaves its doc in draft, do not invoke the next skill: record a `left` note, and ask the person whether to run that review again or stop the run. Autopilot does not answer this. The next skill needs an approved doc (`feature-tech-spec` an approved spec.md); only `feature-plan` asks by itself whether to plan from a draft tech-spec.
- At `feature-implement`'s NEEDS FIXES or NEEDS DISCUSSION question, "Stop here" pauses the run at the `implement` node: do not run `next`, and say that `resume` comes back to that question. The node is done only after READY TO MERGE, or after the person accepted every blocker.

## Stops

- Exit 4 from `next`: a loop reached its `max` (with `on_max: ask`, the default). Ask the person: go on once more (rerun `next` with `--over-max`), or stop the run.
- Exit 5: the playbook file changed since the run started. Show what changed (`git diff` on the file when it is tracked), ask, and on a yes run `show <run-id> --accept-change`. When that exits 5 too (the current node changed kind, or its chain got shorter), stop the run and offer to start a new one. Only the current node is compared: a change to a node the run has left, or one it has not reached, is accepted.
- Exit 2, `is gone`: the playbook file was moved or deleted. Ask the person to restore it, or stop the run.
- Autopilot's hard stops (`_shared/autopilot.md`) stop the run too: leave it `active`, say what stopped it and that `/myspec:playbook resume` continues it.
- A pause after a node that left the tests red on purpose (a `reproduce` step): myspec's verification stop gate reports the red suite at each stop. Say that it is expected and that the run is paused; never weaken the test to quiet it.
- The person says stop: `stop <run-id> --reason "<their words>"`, then report as in End.

## Resume

1. No run id: run `list`. None open → say so. One → use it. Several → ask which.
2. `show <run-id>` prints the run, its current node, the history and loop counts. At a gate it also clears an `ask` from an earlier session: ask the gate again in this one.
3. Autopilot never carries over from an earlier session. When the run was started with `--autopilot`, or nodes still ahead set `autopilot: true`, ask once whether to keep autopilot on for this session.
4. Summarize where the run stands in 3 lines or fewer, then continue the loop from step 1 with the printed node. When the printed `pr` is true, say in that summary that the run may open a pull request. A chain continues at its printed `skill`.

## End

When `status` is `done` or `stopped`, run `report <run-id>` and print its output as it is. It lists the outcome, one line per node, the loops, and the notes by kind, each with "none" when empty, so the person sees every decision autopilot made for them. Add at most 3 lines of your own under it, only for what the report cannot know.
