---
id: P008
type: procedural
hook: "dogfood, end-to-end pipeline run, simulated user, local plugin, cost, filing defects, benchmark session installs programs, Homebrew, shared Redis"
polarity: positive
feature: ""
created: 2026-12-06
validated: 2026-12-27
validation_count: 4
triggers: [dogfood, e2e run, manual pipeline test, simulated user, plugin-dir]
not_for: [single-skill evals (P007), eval baselines]
related: [P007, S001, E001, E002, S002]
---

# Dogfood the pipeline end to end through an interactive pty session

## Procedure (Do This)
1. Run an interactive session in a pty rendered with pyte, typing through a FIFO: `maintainer/research/e2e-dogfood-2026-12-05/driver/`. pyte needs `report_device_status` overridden to answer `\e[?6n`.
2. Launch with `--plugin-dir <repo>` and `--settings '{"enabledPlugins":{"myspec@myspec-marketplace":false}}'`, and unset `CLAUDECODE`. This runs on the subscription login, not an API key.
3. Budget about 1h and 1–3 points of the weekly meter per arm on Opus.
4. File a defect only when a second run reproduces it or the source confirms it.
5. If the background shell running the driver dies (exit 144), check `ps` for the session id first: the driver and the session usually survive and are waiting at a gate. Keep using the same FIFO; never relaunch over it.
6. If stray keys tick options in a multi-select form and the typed text is lost, untick them, press Esc, and send the answer as a normal message.
7. In a session with auto permissions, put a `brew` that refuses first in `PATH`, and compare `brew list --versions` and the Redis keys before and after. Settings are not a wall: only a VM or container is.

## Why This Works
`claude -p` hides AskUserQuestion, so the gates under test never appear. Repeating a run separates defects from model noise.

## What Fails (Reference Only)
- ✗ `screen` hardcopy: the screen came out garbled and keys did not register.
- ✗ Judging after one or two runs: run 1's D3 did not reproduce in run 2, and arm 2 then confirmed it in the source (#621, `maintainer/research/e2e-dogfood-2026-12-05/results-arm2.md`).
- ✗ Giving the session its own Redis by an environment variable: it dropped the variable, used the Redis on 6379, and installed 65 Homebrew packages with the consent of the simulated user (`maintainer/research/large-project-2026-12-23/results.md`).

## Verification
- [ ] Each filed issue cites both runs or a file:line
