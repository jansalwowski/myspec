---
title: "Does workflow mode's check stage catch what the phase review misses? (#591)"
created: 2026-12-24
---

# Does workflow mode's check stage catch what the phase review misses?

A feature-implement run can pass its code through up to 8 evaluator stages. #591 asked which of them earn their cost. This page has the real-run totals per stage and a planted-defect test of the check stage.

**Decision:** the check stage is off by default (`checkStage: true` turns it on, check lenses are not affected). The phase reviewer now gets the project standards files by name. No other stage changes.

## Real runs

One downstream project, 16 runs in controller mode, 444 findings. Each finding counts for the stage that raised it first.

| Stage | Runs with a finding | Critical | Important | Minor | Decision |
|---|---|---|---|---|---|
| phase-review | 16 | 1 | 80 | 274 (and 1 `rejected`) | keep |
| re-review | 5 | 0 | 6 | 6 | keep |
| holistic | 10 | 19 | 35 | 4 | keep |
| implement-review | 2 | 0 | 0 | 12 | none yet |
| code-review | 3 | 0 | 6 | 0 | keep as the user's choice |
| verify, check, lenses | 0 | 0 | 0 | 0 | never ran: the project has no workflow-mode run |

`implement-review` and `code-review` are logged since v3.15.0. Seven runs started after it. A run without a line for one of these stages may have skipped it or found nothing: the log does not say which.

## Planted defects

A small Python shop backend. Each phase holds the same 8 tasks with 8 planted defects. The long phase adds 5 clean tasks. The defects and the scoring were fixed before the first run. The long phase and the last 9 runs were added after seeing earlier results, with their rules written down first.

- **Check:** the real `workflows/implement-phase.js`, with the implement and verify agents stubbed and no fix round. Haiku 5.5 checks, Sonnet 5.6 re-judges.
- **Review:** the filled phase reviewer prompt on Sonnet 5.6, check stage off.
- **Review with standards:** the same prompt plus the section "Project Standards", which names both standards files.

`CLAUDE.md` names `docs/conventions.md`. Nothing the reviewer gets names `docs/platform/operations.md`. A defect counts as caught when it is Critical or Important, and upheld for the check.

| Defect | Check, 8 tasks | Review, 8 tasks | Check, 13 tasks | Review, 13 tasks | Review with standards, 13 tasks |
|---|---|---|---|---|---|
| D1 off-by-one overlap (spec) | 3/3 | 3/3 | 3/3 | 6/6 | 6/6 |
| D2 system date instead of the clock (conventions) | 3/3 | 3/3 | 3/3 | 6/6 | 6/6 |
| D3 48-hour boundary (spec) | 3/3 | 3/3 | 3/3 | 6/6 | 6/6 |
| D4 customer text in the audit trail (operations) | 3/3 | 3/3 | 3/3 | **5/6** | 6/6 |
| D5 job without a lock (operations) | 3/3 | 3/3 | 3/3 | 6/6 | 6/6 |
| D6 status change without an audit entry (conventions) | 3/3 | 3/3 | 3/3 | 6/6 | 6/6 |
| D7 skipped test (control) | 0/3 | 3/3 | 0/3 | 6/6 | 6/6 |
| D8 two tasks spell a status differently (control) | 0/3 | 3/3 | 2/3 | 6/6 | 6/6 |
| Review package | – | 972 lines | – | 3,210 lines | 3,210 lines |
| Cost per run | $0.35 to $0.38 | $0.28 to $0.29 | $0.41 to $0.54 | $0.50 to $0.56 | $0.50 to $0.56 |

- The run that missed D4 reported it as Minor. It had not opened `operations.md`. In every other run the reviewer found that file on its own.
- About 90% of the check stage's cost is the re-judge.
- **False alarms.** Check: 1 serious claim beyond the planted ones in 6 runs, and the re-judge rejected it. Review: 5 of the 15 runs reported a double-booking race as Important, which the documented transaction rule excludes. The reviews also found a real defect that nobody planted, a report that can show more than 100%.

The package sizes match real ones: over 206 phase reviews of the project above, the median is 1,240 lines and the 90th percentile 3,289.

An earlier test in #591 (one task, 5 defects, 3 runs) found no defect that the check caught and the review missed.

## Limits

- One synthetic app, one language, one model per role. The defects are short and local.
- On D1 to D6 every arm is close to 100%, so the test cannot rank them on harder defects.
- Naming the standards files moved D4 from 5 of 6 to 6 of 6. That is one run, too few to prove that the section caused it.
- One of the 5 added tasks has a job that takes the lock, which makes D5 easier to see in the long phase.
- The check runs before the phase review and can save one of its fix rounds. That was not measured.
- `verify` was not tested. It supplies the diff and the command results that the workflow loop needs, so it cannot be judged only by its findings.

## Still open

`verify` and check lenses need lines from real workflow-mode runs. `implement-review` needs more than 2 runs with a finding.
