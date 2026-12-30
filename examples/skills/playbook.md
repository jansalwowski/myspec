# `/myspec:playbook` — examples

A playbook is a named graph of stages: skills, custom prompt steps and gates. The skill runs, resumes, lists, shows, checks, writes and extracts playbooks. The person types the command, or asks for a playbook by name. An agent never starts one on its own.

**Contents**

- [Run autonomous-build](#run-autonomous-build) — a chain under autopilot, a presentation, a gate, a loop with a limit
- [Open a PR without a question](#open-a-pr-without-a-question) — `--pr` on the run approves one pull request
- [An agent starts runs](#an-agent-starts-runs) — two subagents, two features, and who answers the gates
- [Resume in a new session](#resume-in-a-new-session) — the run state brings the agent back to the node it stopped at
- [List the playbooks](#list-the-playbooks) — shipped and project playbooks in one table
- [Show one](#show-one) — the checker's JSON drawn as ASCII in the terminal
- [See it in Visual Buddy](#see-it-in-visual-buddy) — the graph as an inline SVG, a run's node filled
- [Extract one from this session](#extract-one-from-this-session) — the way a feature went becomes a playbook
- [Write a new one](#write-a-new-one) — the person describes their usual order; the agent drafts, shows, writes and checks it
- [A finding](#a-finding) — a loop with no limit, and the fix

## Run autonomous-build

```
/myspec:playbook run autonomous-build invoice-export
```

1. The agent checks the playbook (no findings) and runs `playbook-state.mjs start …/autonomous-build.md --feature invoice-export`. Run id: `autonomous-build-invoice-export-1`. Node `build` sets `autopilot: true`, so the agent asks once whether to run it under autopilot. The person says yes, and the agent announces autopilot.
2. Node `build` is a chain with `autopilot: true`. The agent invokes `/myspec:feature-spec invoice-export --autopilot --no-review` (the chain's next skill is the review), then runs `step` and invokes the next skill, through `feature-implement-review`. It invokes every skill of the chain, and records each decision autopilot made with `note … --kind autopilot` before it moves on. When `feature-plan` offers its hand-off to `feature-implement`, the agent does not take it: the chain already names the next skill.
3. `feature-implement-review` reports no Critical findings. The agent runs `next … --result "implementation reviewed, 2 Medium fixed"`. Node `present`: it writes the summary, how to try the export, and the 4 autopilot decisions.
4. Node `verdict` is a gate. The agent runs `ask`, puts the question, and waits. The person picks `fix` ("the CSV header should be in Polish"). The agent runs `next … --when fix`, fixes it in node `fixes`, and returns to `present`.
5. The person picks `accept`. `code-review` finds one Important issue, so the run takes `review-fixes` and then reviews again, which comes back clean. Then `feature-complete` runs, which stops before the merge (an autopilot hard stop) and asks. The person agrees. The run ends at `done`, and the agent prints `report`: one line per node, the loops, and every autopilot decision.

Had the person asked for fixes a fourth time, `next` would exit 4 (`fixes>present was taken 3 time(s)`), and the agent would ask before going on.

## Open a PR without a question

```
/myspec:playbook run autonomous-build invoice-export --autopilot --pr
```

The agent runs `playbook-state.mjs start … --feature invoice-export --autopilot --pr`. The gate `verdict` still asks. After the person accepts and the review is clean, the state prints node `complete` with the args `invoice-export --pr`. `feature-complete` pushes the feature branch, opens the pull request and does not ask. The end report says `Pull request: approved at the start with --pr` and lists the link under Evidence. The merge stays with the person.

Without the flag, "open a PR when done" in the message does not count: the agent says so at the start, and `feature-complete` asks.

## An agent starts runs

```
Run the modification playbook for invoice-export and for due-dates, each in its own subagent.
```

The request names the playbook, so the agent starts one subagent per feature and quotes this sentence in both tasks. One run reaches a question and its subagent ends its turn with it. The agent puts the question to the person unchanged and sends the answer back to that subagent. It never answers for the person.

For "Change the export and the due dates, use subagents", no playbook is named. The agent starts none. It proposes `/myspec:playbook run modification <feature>` in one line.

## Resume in a new session

```
/myspec:playbook resume
```

`playbook-state.mjs list` shows one open run, `autonomous-build-invoice-export-1`, at node `build`, step 4 (`myspec:feature-plan`). The run was started with `--autopilot`, but autopilot never carries over to a new session, so the agent asks once whether to keep it on. The person says yes. The agent says where the run stands in 3 lines and invokes `/myspec:feature-plan invoice-export --autopilot`.

## List the playbooks

```
/myspec:playbook
```

The agent runs `node "<plugin lib>/playbook-check.mjs" --list ai/playbooks` and prints its lines as a table:

| Name | Source | Description |
|---|---|---|
| autonomous-build | shipped | Spec to reviewed implementation with no questions, then a presentation for the person to accept |
| bugfix | shipped | Fix a bug with a regression test and a code review, and update the feature docs only when the fix changes what they say |
| docs-after-code | shipped | The code is already changed; bring spec.md and tech-spec.md up to it, review them, and close the feature |
| mockup-first | project, replaces shipped | Requirements and mockups first, an autonomous build, then a live demo and review |
| modification | shipped | Change a feature that is already implemented, from updated docs to a merged branch (a wording-only change ends at its committed docs) |
| new-feature | shipped | The standard path for a new feature, from spec to a merged branch |
| research-first | shipped | Start from a problem, research it, then build a new feature or change an existing one |

## Show one

```
/myspec:playbook show autonomous-build
```

The agent runs `node "<plugin lib>/playbook-check.mjs" playbooks/autonomous-build.md --json`, gets exit 0, and draws:

```
build    chain · autopilot  spec … implement-review, 7 skills
  ↓
present  prompt  "Present the result to the person: …"
  ↓
verdict  gate    "How do you want to go on?"
  → review (accept)   → fixes (fix)   → stopped (stop)
fixes    prompt  "Fix what the person asked for …"   → present (max 3)
review   skill   code-review
  → review-fixes (Critical or Important findings, max 2)   → complete (else)
review-fixes prompt "Fix the review's Critical and Important findings …"   → review
complete skill   feature-complete  ↓
done     end     Feature complete
```

## See it in Visual Buddy

```
/myspec:playbook show mockup-first --visual
```

The agent runs `node "<plugin lib>/playbook-view.mjs" playbooks/mockup-first.md`. It prints a fragment: a heading, the description and one SVG. Skills are solid boxes, chains double, prompts dashed, gates rhombi, checks hexagons, ends pills. Loops run back along a lane at the side, labelled with their `max`. The agent starts Visual Buddy, writes the fragment as `playbook-mockup-first-1.html`, and gives the person the URL. During a run, `--current demo-ok` fills the node the run is on.

## Extract one from this session

The person finished a feature with requirements, mockups, a quiet spec-to-implement run, two rounds of code-review and debugging, then feature-complete.

```
/myspec:playbook extract current my-way
```

1. The agent lists the stages of this conversation, leaving out `bootstrap` and the skills that ran inside other skills. The live demo the person asked for between implement and code-review becomes a `prompt` stage in their words.
2. It generalizes. It asks the person to confirm that `invoice-export` becomes `{feature}` and issue `#212` is dropped. The four pipeline skills that ran with no input become one `chain` with `autopilot: true`. The person's "the mockups look right, go" took the recommended option, so the agent proposes autopilot there; the person wants to see mockups each time, so it becomes a gate. code-review → debugging → code-review becomes a loop with `max: 3`.
3. It shows the draft as ASCII with one line per generalization. The person renames the demo prompt. The agent asks whether they accept the draft, and they say yes. The agent writes `ai/playbooks/my-way.md`, and `check` prints `no findings`.

For an ended session, `extract last my-way` runs `playbook-extract.mjs draft last --name my-way` on `.claude/state/metrics/runs.jsonl` and starts from its draft. The agent says the draft rests on one example.

With more examples, `extract 3f2a9c1e 8b04d7aa 51c6e0f2 my-way` runs `draft 3f2a9c1e 8b04d7aa 51c6e0f2 --name my-way`. The third session never ran `feature-complete`, so the script leaves it out and says so. In the other two, `security-review` ran only once: the draft flags it "seen in 1 of 2 sessions", and the person decides to keep it behind a gate.

## Write a new one

```
/myspec:playbook new fix-and-pr
```

1. The person: "Reproduce the bug with a failing test, find the root cause, fix it, run code-review, then ask me before the PR."
2. The agent maps the stages: `prompt` (failing test), `myspec:root-cause-debugging`, `prompt` (fix), a `check` with the test command from the topology file (fail goes back to fix, `max: 3`, `on_max: stop`), `code-review`, a `gate` ("Open the PR?", options `[open, hold]`), a `prompt` that opens the PR after `open`, and `end` nodes. Stages that only go on to the next one get no edge.
3. It shows the draft as ASCII, the person renames the gate question, and the agent writes `ai/playbooks/fix-and-pr.md`.
4. `playbook-check` prints `playbook-check: no findings`.

## A finding

The person added `fixes → demo` without a limit:

```
P6 demo: the loop demo → fixes → demo has no gate and no edge with max
  fix: add max: N to one of its edges, or a gate in the loop

playbook-check: 1 finding(s)
```

The agent offers the fix (`max: 3` on `fixes → demo`), applies it to the project playbook after the person agrees, and runs the check again.

A node that names `myspec:playbook` (to run another playbook) is refused, because only the person can start that skill:

```
P7 inner: myspec:playbook runs only when the person types it (disable-model-invocation), so the run cannot invoke it
  fix: replace the node with a prompt node that asks the person to run it; a playbook cannot run another playbook
```
