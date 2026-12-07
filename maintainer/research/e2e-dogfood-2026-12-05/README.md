---
title: "Dogfood run: end-to-end pipeline test"
created: 2026-12-05
---

# Dogfood run

A manual end-to-end test of the whole feature pipeline, from init through a feature-update round, on a fictional Python project. A simulated user drives it and blind judges score it. It complements `evals/`, which tests one skill and one behaviour at a time.

| File | Contents |
|---|---|
| [brief.md](./brief.md) | The `jot` project, the two features, the persona and fact sheet, the run protocol, and the planted-flaw probes |
| [rubric.md](./rubric.md) | Deterministic checks (Part A), judged dimensions (Part B), cost and friction (Part C), probes (Part P), and the verdict rules |
| [results-run1.md](./results-run1.md) | Run 1 (arm 1, 2026-12-06): scores, defects D1–D8, rubric corrections |
| [results-run2.md](./results-run2.md) | Run 2 (arm 1 repeat): which defects reproduced, new D9, filed issues |
| [results-arm2.md](./results-arm2.md) | Arm 2 (worktree): D3, D4 and D8 confirmed and filed, evidence added to the earlier issues |
| [results-probes-arm3.md](./results-probes-arm3.md) | Probes P1-P4 and arm 3 (autopilot): P1, P2 and P4 pass, P3 fails; autopilot skipped the pipeline; filed #609-#611 |
| [driver/](./driver/ptydrv.py) | The pty driver (`ptydrv.py`, needs `pyte`) and helpers `say`, `key`, `wait`, `snap`, `last`, `turn`; set `RUN` to the run directory. `launch.sh.example` shows the flags |

**Status:** runs 1 and 2 (arm 1), arm 2 (worktree), probes P1-P4 and arm 3 (autopilot) are done, driven interactively through a pty so they ran on the subscription login rather than an API key.
