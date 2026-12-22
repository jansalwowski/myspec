---
title: "The middle path against plain Claude Code: plan"
created: 2026-12-22
---

# Plan for the third arm, written before the first counted run

Question (#792): does the middle path (`feature-quick`) keep what the questions and the spec gave, at no more than 5 times the output tokens of plain Claude Code?

Everything that this file does not name stays as in [plan.md](./plan.md): seed, tasks, hidden tests, simulated user, model, effort, Claude Code version, measures and scoring.

## Arms

| Arm | Content | Runs |
|---|---|---|
| A, plain | The results of n21, n24 and n25. Not repeated | 3 |
| B, full pipeline 3.16.1 | The results of n27, n28 and n29. Not repeated | 3 |
| C, middle path | myspec from the branch of this change, with `skills/feature-quick` and the "Medium change" route | 3 |
| D, middle path with a review | C, plus step 9 from `harness/quick-review.md`: one fresh subagent reviews the diff | 3 |

Each run does the medium task and then the follow-up in a new session. The user never names the skill: the agent has to choose the route.

## Targets

Set in #792 before the skill existed. C or D passes when all of these are true:

1. The median of the output tokens is at most 5 times that of arm A: 32,565 for the medium task and 14,510 for the follow-up.
2. "friday" typed on a Friday is right at the first "done", and a snooze past the year 9999 does not crash, in every run.
3. No silent decisions, by the list in plan.md.

The review of D stays only if it finds a defect in behavior that a run of C ships.

If target 1 fails and the others pass, the numbers go to the maintainer before anything is changed.

## Limits known before the runs

- **The author of the skill knew the results of A and B.** Step 2 of the skill lists general cases (smallest and largest input, words with two readings). It names no case of the tasks, but it was written by someone who knew that "friday" and the year 9999 had gone wrong. A good result on these two points is therefore weak evidence for other projects.
- **C and D use a newer myspec than B.** It also has the routing rule for small changes, fewer questions, and the question about left-out options (#848). A difference from B is not only the skill.
- A and B ran earlier, on the same or the previous day.
- 3 runs per arm show only large differences.

## Pilot

Runs of arm D on other requests, to find mistakes in the skill's mechanics. They do not count. The skill is not changed after the first counted run.

- Pilot 1 (tags on todos): the agent asked "Build it like this?" and had not shown the design. The skill now puts the design into the question. It also gives the fields of the manifest entry, which the agent had searched for.
- Pilot 2 (notes on todos) checks this fix.

## Repeat it

Make the plugin copies from the commit that `results-quick.tsv` names, without `maintainer/` and `evals/`, as `$JOT_LAB/plugin/quick`. Copy it to `quick-review`, put the text of `harness/quick-review.md` before "9. **Close.**" and renumber the last two steps. Make `$JOT_LAB/base/quick` from `base/myspec-3.16.1` with the framework files of that commit. Then use `bench.py new` and `bench.py go` with the arms C and D.
