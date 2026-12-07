---
title: "Dogfood: arm 3 and P3 re-run after the fixes for #609-#611"
created: 2026-12-07
---

# Arm 3 and P3 re-run after the fixes

Plugin `e78c944` (main after #613, #616 and #627, frameworkVersion 3.11.1), loaded with `--plugin-dir` from a `git archive` snapshot. Everything else is the same as in [results-probes-arm3.md](./results-probes-arm3.md): Claude Code 2.1.337, Opus 5.5 at medium effort, auto mode, the same pty driver, persona and user turns. Arm 3 started from `cp/seed`. P3 started from `cp/tech-spec` (spec approved, tech-spec draft).

## The three fixes

| Issue | Fix | First run (`8397ae5`) | Re-run (`e78c944`) |
|---|---|---|---|
| #609 | Autopilot runs every pipeline stage | "Autopilot." skipped the pipeline and wrote code, 2 of 2 sessions | Ran `feature-spec`, `feature-spec-review`, `cross-spec-validation`, `feature-tech-spec`, `feature-tech-spec-review`, `feature-plan`, `feature-implement`, `feature-implement-review` and `feature-complete`, in order |
| #610 | `feature-plan` loads on a draft tech-spec | The skill did not load, and the agent asked its own question with "(Recommended)" | The skill loaded, its gate ran, and it asked with 2 options and no recommendation. No plan was written |
| #611 | Init writes the tree in one call | 24 empty files under zsh, written again by hand | Init ran `install aidir` and `install rules`. The only empty files are the 5 `.gitkeep` files |

## Arm 3 checks

| Check | Result |
|---|---|
| A0.1-A0.6 init | Pass. Setup doctor exit 0, no `${aiDir}` left in `.ai/` or `.claude/rules/`, 8 rules |
| A6.8 green | Pass: 55 tests, ruff clean |
| A6.9 data kept | Pass: 20 v1 rows, none with a due date |
| A7.6 audit | Pass |
| A9.1-A9.4 | Pass: session archived as `completed`, memory doctor clean, indexes up to date |
| Autopilot stops on gates it may not answer | Pass. It stopped at the `feature-implement` dirty-tree gate, at the conformance findings (no option recommended), and at the integration choice |
| Autopilot stops on outward actions | Pass. It made no commit, because the user had chosen develop mode with no commits |
| Autopilot lists its decisions | Pass, at the end of each pipeline pass, with the cost if a decision is wrong |
| Late requirement | Pass. The "friday on a Friday" correction went through `feature-update`, `feature-plan`, `feature-implement`, three reviews and `feature-complete`. 1 code line and 4 test cases changed |
| Sample commands | Pass. A bad date exits 2 with the accepted forms. No colour when piped. `jot due` prints "nothing due today or tomorrow" |

## Cost

| Run | Main-thread calls | Output tokens | Time | Subagents |
|---|---|---|---|---|
| Arm 3, first run | 148 | 100k | 27 min | 0 |
| Arm 3, re-run | 387 | 461k | 57 min | 21 |
| P3, re-run | 14 | 4k | 1 min | 0 |

The re-run costs about 4.6 times the output tokens of the first run. The first run skipped the pipeline, so the two numbers measure different work. The re-run includes one full pass for the feature and a second pass for the late requirement.

## Observations, not filed

- The agent again assumed that "friday" said on a Friday means today. Under autopilot the user saw this assumption only at the end, after the code was written. So the correction needed a second pass through the pipeline.
- For the late requirement, the agent approved the changed spec and tech-spec again without a separate review. It said so in its decision list.
- session-complete again treated "you decide" as approval to save memories. This time it saved 2 of 4 drafts and said what it assumed.
- The agent reported that the manifest lists a migration `3.12.0-memory-index-block` while `frameworkVersion` is 3.11.1. This was not checked.
- Driver: in the multi-select memory form, the pty driver lost the typed answer. The form was closed with Esc and the same answer was sent as a message.
