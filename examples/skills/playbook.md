# `/myspec:playbook` — examples

A playbook is a named graph of stages: skills, custom prompt steps and gates. The skill lists, shows, checks and writes playbooks. It runs only when the person types it.

**Contents**

- [List the playbooks](#list-the-playbooks) — shipped and project playbooks in one table
- [Show one](#show-one) — the checker's JSON drawn as ASCII in the terminal
- [Write a new one](#write-a-new-one) — the person describes their usual order; the agent drafts, shows, writes and checks it
- [A finding](#a-finding) — a loop with no limit, and the fix

## List the playbooks

```
/myspec:playbook
```

| Name | Source | Description |
|---|---|---|
| autonomous-build | shipped | Spec to reviewed implementation with no questions, then a presentation for the person to accept |
| mockup-first | project, replaces shipped | Requirements and mockups first, an autonomous build, then a live demo and review |
| modification | shipped | Change a feature that is already implemented, from updated docs to a merged branch |
| new-feature | shipped | The standard path for a new feature, from spec to a merged branch |
| research-first | shipped | Start from a problem, research it, then build a new feature or change an existing one |

## Show one

```
/myspec:playbook show autonomous-build
```

The agent runs `node "<plugin lib>/playbook-check.mjs" playbooks/autonomous-build.md --json`, gets exit 0, and draws:

```
build    chain · autopilot  spec → spec-review → tech-spec → tech-spec-review → plan → implement → implement-review
  ↓
present  prompt  "Present the result to the person: …"
  ↓
verdict  gate    "How do you want to go on?"
  → review (accept)   → fixes (fix)   → stopped (stop)
fixes    prompt  "Fix what the person asked for …"   → present (max 3)
review   skill   code-review  ↓
complete skill   feature-complete  ↓
done     end     Feature complete
```

## Write a new one

```
/myspec:playbook new bugfix
```

1. The person: "Reproduce the bug with a failing test, find the root cause, fix it, run code-review, then ask me before the PR."
2. The agent maps the stages: `prompt` (failing test), `myspec:root-cause-debugging`, `prompt` (fix), `code-review`, a `gate` ("Open the PR?", options `[open, hold]`), two `end` nodes.
3. It shows the draft as ASCII, the person renames the gate question, and the agent writes `ai/playbooks/bugfix.md`.
4. `playbook-check` prints `playbook-check: no findings`.

## A finding

The person added `fixes → demo` without a limit:

```
P6 demo: the loop demo → fixes → demo has no gate and no edge with max
  fix: add max: N to one of its edges, or a gate in the loop

playbook-check: 1 finding(s)
```

The agent offers the fix (`max: 3` on `fixes → demo`), applies it to the project playbook after the person agrees, and runs the check again.
