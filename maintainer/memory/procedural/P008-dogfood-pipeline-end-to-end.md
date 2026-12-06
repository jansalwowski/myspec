---
id: P008
type: procedural
hook: "dogfood, end-to-end pipeline run, simulated user, local plugin, cost, filing defects"
polarity: positive
feature: ""
created: 2026-12-06
validated: 2026-12-06
validation_count: 1
triggers: [dogfood, e2e run, manual pipeline test, simulated user, plugin-dir]
not_for: [single-skill evals (P007), eval baselines]
related: [P007, S001]
---

# Dogfood the pipeline end to end through an interactive pty session

## Procedure (Do This)
1. Run an interactive session in a pty rendered with pyte, typing through a FIFO: `maintainer/research/e2e-dogfood-2026-12-05/driver/`. pyte needs `report_device_status` overridden to answer `\e[?6n`.
2. Launch with `--plugin-dir <repo>` and `--settings '{"enabledPlugins":{"myspec@myspec-marketplace":false}}'`, and unset `CLAUDECODE`. This runs on the subscription login, not an API key.
3. Budget about 1h and 1–3 points of the weekly meter per arm on Opus.
4. File a defect only when a second run reproduces it or the source confirms it.

## Why This Works
`claude -p` hides AskUserQuestion, so the gates under test never appear. Repeating a run separates defects from model noise.

## What Fails (Reference Only)
- ✗ `screen` hardcopy: the screen came out garbled and keys did not register.
- ✗ Filing after one run: run 1's D3 looked major and was noise in run 2 (`maintainer/research/e2e-dogfood-2026-12-05/results-run2.md`).

## Verification
- [ ] Each filed issue cites both runs or a file:line
