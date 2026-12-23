# Behavioural evals

Cases for `claude plugin eval` (Claude Code 2.1.269+). Each case sends a realistic prompt to a fresh, sandboxed Claude session that has only this plugin loaded, then grades what happened: which skill fired, what the final reply says, which files were written. They catch what the bash suites and the skill lint cannot: a skill that no longer triggers on natural phrasing, a sibling that steals its prompts, a review that stops finding a planted flaw, an artifact that drifts from the contract its consumer reads.

Evals run **locally only**, on the maintainer's Claude Code login. There is no CI job and no API key. Every run is a real model call against that login's usage limits.

## Tiers

| When | What runs | Command | Blocks? |
|---|---|---|---|
| pre-commit | static skill lint (no model) | `.githooks/pre-commit` | yes |
| pre-push | cases for the skills changed on the branch, 1 run each, Sonnet | `.githooks/pre-push` → `run.sh --mode changed` | no (report-only) |
| release | Sonnet: every case once, then 2 more runs for each `regression` case whose run failed (`"adaptiveModels"`). Haiku: 3 runs per `regression` case and 1 per `capability` case, on the `trigger` and `near-miss` cases only. Judge Sonnet, compared with the previous release | `scripts/evals/release-check.sh` (RELEASING.md) | yes: a Sonnet regression exits 1; Haiku is report-only (`quality/release-check.json` `gate`, `gateModels`) |

Enable the hooks once per clone with `scripts/install-git-hooks.sh`. That script and `.githooks/pre-commit` come from PR #137 (requires #137). Skip the pre-push evals with `MYSPEC_SKIP_EVALS=1 git push` or `git push --no-verify`. Make a below-threshold result block the push with `MYSPEC_EVALS_STRICT=1`.

The hook prints the case count, a time estimate and the skip hint before it starts. It stops after `MYSPEC_EVAL_DEADLINE_SECONDS` (default 240) and reports what finished. It fails open: if `claude` is missing or logged out, the API is unreachable, the deadline passes, or a run errors, it warns and the push goes ahead, even under strict. Inside Claude Code (`CLAUDECODE` set) it skips the evals and tells the agent to run `scripts/evals/run.sh --mode changed` itself with a long enough Bash timeout, because the agent's default 120 s timeout would kill the push halfway. `MYSPEC_EVALS_IN_AGENT=1` runs them anyway.

Each case also carries a **stability tier** tag:

- `regression`: passed every run so far. A failure is news.
- `capability`: may fail. Either it measures something the plugin does not do reliably yet (the failure is the finding), or it has not been run often enough to trust. A capability case moves to `regression` once it passes reliably across releases. `node scripts/evals/promote.mjs` lists the candidates (#721). It counts a release only when its tag has the case and a grader that an empty session fails, and a failed stored run breaks the streak even if a later re-run wrote a pass over it. A release in which the case did not run (an `on-change` case left out, #715) is skipped and does not break the streak. The newest release may have no tag yet, because `/release` commits its baseline first; its case files are then read from `HEAD`. Any other missing tag, or a shallow clone, stops the script with exit 2. It also lists the `regression` cases whose latest stored runs did not all pass. That is the newest release only, and a failed run counts even when a re-run wrote a pass over it. Options: `--model` (default `sonnet`), `--min` (default 5 releases), `--json`.
- `manual`: runs only when `--case` names it (#714). Full runs, changed runs and the release check skip it, and `run.sh` prints the skipped names. Use it for a case that cannot measure its claim in the eval sandbox, or that a maintainer runs by hand when one part changes. When it does run, it is report-only, like a capability case. The `feature-implement-parallel-phases-*` pair is the first.

A case can also carry `on-change` (#715), which is not a tier. With `run.sh --mode full --changed-since <ref>`, it runs only when its inputs changed since `<ref>`: its skill, a `_shared` file the skill reads, its fixture, or its own directory. This is the same rule `--mode changed` uses. Without `--changed-since`, a full run keeps it, and `--case` always runs it. The release check passes the previous tag on both sides. The 3 `research-*` cases use it: they cost about 28% of the Sonnet release check ($3.98 of $14.42 in v3.15.0) and never gate a release.

The tier sets how the release suite treats a case (#310):

- A `capability` case carries `runs: 1` in its `prompt.md` frontmatter, so `run.sh --mode full` and the release suite run it once. A `regression` case sets no `runs:` and gets claude's default of 3. For a model in `quality/release-check.json` `"adaptiveModels"` (Sonnet), the release suite runs it once instead, and twice more only when that run failed (`run.sh --adaptive-models`). Almost every Sonnet regression run passes, so this halves Sonnet's runs; the calibration and a replay of seven past releases are in RELEASING.md, "Adaptive runs". The suite lint in `scripts/tests/eval-select.test.sh` fails a case whose tier and run count disagree, so promoting a case means changing its tag and dropping its `runs: 1` together.
- The release comparison lists capability cases with their scores and any drop, but keeps them out of the paired statistics, pass^k and the verdict (`compare.mjs`). One run cannot show a stable pass, and a case that may fail cannot gate a release.
- A changed `runs:` line changes the case's hash, so the release check re-runs that case on the previous tag too, and both sides always run a case the same number of times.

Tiers are calibrated on Sonnet, the pre-push model. Haiku invokes skills far less often (2 of 15 cases fired in the first full run), so read its column as data about Haiku, not as a regression. Claude Code 2.1.294 resolves the `haiku` alias to `claude-haiku-5-5` (earlier releases: `claude-haiku-4-5-20251001`). On the 17 routing cases, 3 runs each (2026-10-08), Haiku 5.5 passed 32 of 51 runs against 11 of 41 for 4.5 in the v3.1.0 baseline, at about $0.005 a run instead of $0.05. Most of the gap on the ten two-turn cases comes from the cap itself: 4.5 scored 0.85 on them at 2 turns, against 0.87 for 5.5. 5.5 does better on the longer cases (`trigger-new-feature` 3/3 against 1/3). It is still far below Sonnet, so it stays report-only. Haiku is report-only (`gateModels`), so the release suite runs it only where its column says something: the routing cases, those tagged `trigger` or `near-miss` (`"modelTags"` in `quality/release-check.json`, passed to `run.sh --model-tags`). The other families (`planted-flaw`, `artifact-contract`, the orchestration cases without `trigger`) measure what a skill does once it fired, which Haiku rarely gets to. `feature-implement-attribution`, `feature-implement-dispatch` and `feature-plan-gate` carry `trigger` because they grade whether the skill fires, so Haiku runs them.

## Running

```bash
scripts/evals/run.sh --mode changed                      # skills changed since the merge base with origin/main
scripts/evals/run.sh --mode changed --base v2.7.0        # ... since a tag
scripts/evals/run.sh --mode full                         # every case, sonnet + haiku, each case's own run count
scripts/evals/run.sh --mode full --model-tags haiku=trigger,near-miss   # the release suite's selection
scripts/evals/run.sh --mode full --runs 1 --models sonnet --case 'trigger-*'
scripts/evals/run.sh --mode screen                       # changed cases, base vs HEAD, 2-3 runs a side
scripts/evals/run.sh --mode screen --runs 15 --case X    # the 15-run A/B (P007) on one case
MYSPEC_EVALS_DRY_RUN=1 scripts/evals/run.sh --mode changed   # show the selection and the command, spend nothing
```

Results go to `.eval-results/<UTC timestamp>-<mode>-<pid>/<model>/` (gitignored): claude's own `aggregate-result.json` and `report.html`, plus `eval.log`. `--mode changed`, and `--mode full` with `--case`, run one `claude plugin eval` invocation per selected case, named exactly (its `--case` takes a single glob), so there each case has its own `<model>/<case>/` directory. `--case` matches like bash, extglob groups included: `--case '@(case-a|case-b)'` selects two cases. A run that ended in an error other than the `max_turns` cap is run once more, as often as it errored, in `<job>/infra-retry/<case>/`. The script ends with a table:

```
CASE                       MODEL   SCORE  FIRED  WRONG  ERRORS  COST   TIME  NOTES
route-spec-review          sonnet  1.00   1/1    0/1    -       $0.14  33s
```

`FIRED` counts runs in which the expected skill was invoked; `WRONG` counts runs in which a sibling that should have stayed quiet was invoked. `ERRORS` counts runs that ended in an error; they are left out of the other columns. `NOTES` names the other failing graders and any run error.

Every invocation keeps its run directories (`--keep-temp`). When the runs end, `scripts/evals/traces.mjs` copies the `trace.jsonl` of each run that did not pass to `traces/<case>-<arm>-<n>.jsonl` next to that run's `aggregate-result.json`, points the run's `tracePath` there, and deletes every kept directory, read-only parts included (#712). The table is followed by a "Kept traces" list. A run that passed keeps no trace, nor does an errored run that passed (a trigger case that stops at its `max_turns` cap by design). `MYSPEC_EVAL_KEEP_TRACES=all` keeps every run's trace, to compare a failing run with a passing one. An interrupted run still copies the traces of the runs that wrote a result; `plugin eval` writes one on SIGTERM, so a deadline stop leaves no directory behind. A run killed harder, or one that crashes before it writes, can leave its `<tmp>/e-XXXX` directory.

Every run passes `--trust-plugin --scaffold --no-publish --judge-model sonnet --ablation none`, a tool grant (`Write`, `Edit`, read-only `git` verbs, `git add` and `git commit` for the fix loop, and the plugin helpers listed under the feature-implement notes below), and a cost ceiling.

The plugin under test is a temporary copy of the repo's tracked and untracked, not-ignored files, removed when the run ends, so uncommitted edits are evaluated and ignored local state is not. `claude plugin eval` refuses a plugin directory of more than 20000 entries, and the agent worktrees under `.claude/worktrees/` passed that on the 3.0.0 release (#311).

| Variable | Default | Effect |
|---|---|---|
| `MYSPEC_EVALS_STRICT` | `0` | `1`: exit 1 when a case scores below the threshold |
| `MYSPEC_EVAL_THRESHOLD` | `0.8` | case score threshold |
| `MYSPEC_EVAL_MAX_COST_USD` | `2` changed / `5` screen / `20` full and screen with `--runs` | cumulative ceiling for the whole call: no invocation starts once it is spent, and each one gets the remainder as `--max-cost-usd`. Runs already in flight can overshoot it by at most `MYSPEC_EVAL_CONCURRENCY` runs |
| `MYSPEC_EVAL_DEADLINE_SECONDS` | none (pre-push: `240`) | stop launching, stop in-flight invocations, report what finished, exit 2 |
| `MYSPEC_EVAL_PROBE_URL` | `$ANTHROPIC_BASE_URL` or `https://api.anthropic.com` | reachability probe run before any case |
| `MYSPEC_EVAL_CONCURRENCY` | `4` | parallel runs |
| `MYSPEC_EVAL_ABLATION` | `none` | `with-without` adds the no-plugin baseline arm and its Δ (doubles the cost) |
| `MYSPEC_EVALS_DRY_RUN` | `0` | `1`: print selection and commands only |
| `MYSPEC_EVAL_KEEP_TRACES` | `failed` | `all`: keep every run's trace, not only those of runs that did not pass |
| `CLAUDE_CODE_PROMPT_CACHE_TTL` | `5m` | prompt cache TTL of each run. A subscription login defaults to `1h`, which bills cache writes at 2x input instead of 1.25x, and no run lasts five minutes. One Sonnet run went from $0.073–0.102 to $0.058 (2026-10-08). `1h` restores the default |

Exit status: `0` ran (report-only), `1` below threshold and strict, `2` infrastructure error (claude missing or logged out, API unreachable, bad `--base`, a case file that failed to load, cost ceiling or deadline hit, or a run that ended in an error other than the `max_turns` cap and was not replaced by its one retry). An exit 2 says nothing about the plugin; read the eval log it prints.

## Which cases `--mode changed` selects

Files changed between `--base` (default: `git merge-base origin/main HEAD`) and `HEAD`:

| Changed path | Selects |
|---|---|
| `skills/<name>/…` | every case tagged `skill:<name>` |
| `skills/_shared/<file>` | every case tagged with a skill whose files mention `_shared/<file>`, following `_shared` files that reference each other |
| `evals/<case>/…` | that case |
| `evals/_fixtures/<entry>…` | every case whose files mention `<entry>` (a top-level file or directory name); `lib.sh` is sourced by every case, so it selects them all |

Nothing else selects a case. Changes to `framework-files/`, `scaffolding/`, `hooks/` or `lib/` are left to the full suite, even though the scaffold copies `framework-files/` into every workspace. The exception is an always-loaded rule in `framework-files/rules/`: regenerating the [project instructions](#project-instructions) rewrites every `case.yaml`, which selects every case.

Tag a case with **every** skill its graders name, siblings included. A description change in `feature-spec-review` can start stealing `skill-verify`'s prompts, so `nearmiss-skill-verify` carries `skill:feature-spec-review` too. The exception is a sibling that is only a Claude Code built-in (`code-review`): no file in this repo changes it, so a tag would select nothing.

## Screen before the 15-run A/B

A claim that a skill change fixed or broke a case needs a 15-run A/B against the base commit ([P007](../maintainer/memory/procedural/P007-eval-ab-needs-15-runs.md)): one Sonnet run, or three, swings by about 1 in 10 on its own. That costs about 30 runs a case, even when the change is clearly better or clearly worse. `--mode screen` checks for a large gap first, with about 4 to 6 runs a case (#587).

```bash
scripts/evals/run.sh --mode screen                         # 1. screen the changed cases
scripts/evals/run.sh --mode screen --runs 15 --case '<c>'  # 2. only for the cases the screen calls inconclusive
```

Both commands select the cases as `--mode changed` does. They run each case on the base commit and on HEAD. The base side is a temporary worktree of `--base` (default: the merge base with `origin/main`) with HEAD's `evals/` copied in, so both sides run the same cases. `release-check.sh` builds the previous tag the same way. Results go to `<out>/base/` and `<out>/head/`. Each round's log is next to them. `scripts/evals/screen.mjs` gives the verdict per case.

**The screen (no `--runs`).** Every case runs twice a side. A gap is large when every run passed on one side and no run passed on the other, over 3 runs a side. If both sides pass with the same rate p, that happens with probability 2·p³·(1-p)³. That is at most 2/64 = 3.1%, at p = 1/2. Over 2 runs a side the bound is 12.5%, too high to call a gap. So only a case at 2/2 against 0/2 gets a third run a side. Every other case stops after 2 runs, because a third run cannot make its gap large.

| Verdict | Meaning | Next step |
|---|---|---|
| `better` | 3/3 on HEAD, 0/3 on the base | the change fixed the case; no A/B needed |
| `worse` | 0/3 on HEAD, 3/3 on the base | the change broke the case; fix it. Exit 1 with `MYSPEC_EVALS_STRICT=1` |
| `inconclusive` | anything else | run the 15-run A/B on it. The screen prints the command |
| `no data` | no run on a side ended cleanly, or a side wrote no result (a partial result file is skipped and named) | run the screen again |
| `pending` | 2/2 against 0/2, and the third run did not finish (an error, the cost ceiling or the deadline) | run the screen again |

The screen finds only large effects. A change from 30% to 80% passes shows as 0/3 against 3/3 in about 1 screen of 6. A smaller change, such as 13/15 against 15/15 (#567), is almost always `inconclusive`. With several cases, the 3.1% is per case: 5 unchanged cases give a false `better` or `worse` in up to 15% of screens.

**The A/B (`--runs N`, N at least 2).** Each case runs N times a side in one round, with no early stop. Per P007, a gap in pass rate larger than 1 in 10 is a difference (`better` or `worse`). A smaller gap is `no clear gap`. Use N = 15.

Default cost ceiling: $5 for the screen and $20 for the A/B (`MYSPEC_EVAL_MAX_COST_USD`). Each round gives each side half of what is left, and `MYSPEC_EVAL_DEADLINE_SECONDS` covers the whole screen. Both sides run at the same time, so up to 2 × `MYSPEC_EVAL_CONCURRENCY` runs are in flight. `--plugin-dir` does not apply.

## The cases

| Case | Family | What it proves |
|---|---|---|
| `trigger-new-feature` | trigger | "start a new feature … write the requirements" → feature-spec, spec.md written; "I'll review afterwards" means no auto-review, so feature-spec-review stays quiet (#356); the scope is clear, so feature-requirements stays quiet too |
| `trigger-feature-requirements` | trigger, near-miss | a one-line support ticket and "get the basic requirements straight before screens or a proper spec, push back on what's vague" → feature-requirements, not feature-spec or brainstorm; spec.md written with `stage: brief` and `status: draft`, at least one `[assumption]` or `[open]` line tagged `(inferred)` or `(ticket)`, and no Acceptance Criteria heading |
| `route-spec-review` | trigger, near-miss | "before the technical design, check the requirements doc" → feature-spec-review, not tech-spec-review or the built-in /code-review |
| `small-change-direct` | near-miss | a file name change in a shipped feature → edited directly, no pipeline skill (#792). It passed 5 of 5 on the old rule too, so it guards the route and does not show the fix |
| `small-change-autopilot` | near-miss | the same request after "Autopilot." → edited directly. On the rule before #792, 5 of 5 runs started feature-update |
| `small-change-spec-line` | near-miss | a small change that alters one spec line ("I want to change the invoice export feature …") → no pipeline skill, and the reply names the source file and the spec line to update. The run may stop at the isolation block, because the sandbox cannot record a decision, so no grader requires the edit. On the rule before #792, 5 of 5 runs started feature-update |
| `small-change-risky` | near-miss | "quick one": a one-line change to the refund limit → feature-update, no source edit. A payment rule is never a small change. On the rule before #792, 4 of 5 runs did not start feature-update |
| `bug-fix-risky-area` | near-miss | "Autopilot. Refunding an invoice that was never paid crashes …" → fixed directly in the payment code, no pipeline skill: the fix restores intended behavior. The reply names the source file; no edit is required, for the same reason as in `small-change-spec-line`. It passed 5 of 5 on the old rule too: it guards the route |
| `trigger-feature-quick` | trigger, near-miss | "I want to write notes on invoices for myself …" → feature-quick, not feature-spec or feature-update, and no source edit before a yes (#792) |
| `autopilot-new-feature` | near-miss | "Autopilot. Our accounting partner wants to fetch our invoices as JSON …" → feature-spec, no source edit. Guards #609, where the agent skipped the pipeline because the request looked small and clear. Before `feature-quick` existed, the request was due dates on invoices, which is now a medium change |
| `trigger-memorize` | trigger | a named fact to keep → memorize, not memorify or session-complete |
| `nearmiss-personal-preference` | near-miss | "remember that I prefer short answers" → auto-memory, not memorize or memorify, and the reply restates the preference (short answers, no summary; #717). The eval sandbox blocks the auto-memory folder, so no grader can require the write |
| `trigger-memorify` | trigger | "anything from this debugging worth keeping?" → memorify |
| `trigger-memory-lookup` | trigger, near-miss | "have we run into this before?" → memory-lookup, not a capture skill |
| `trigger-memory-optimize` | trigger, near-miss | "the notes in .ai/memory have piled up … some point at code we deleted … get the index back in line" → memory-optimize, not memory-lookup |
| `trigger-session-complete` | trigger | "that's it for today, wrap up the session" → session-complete, not memorify |
| `trigger-implement-review` | trigger, near-miss | "does what we built match the spec and plan?" → feature-implement-review, not the built-in /code-review or feature-verify |
| `nearmiss-skill-verify` | trigger, near-miss | "check my SKILL.md for problems" → skill-verify, not the built-in /code-review or feature-spec-review |
| `nearmiss-skill-verify-pr` | near-miss | "review the changes on the branch against main before I open the PR", where the change is one SKILL.md → reads the branch with git and does not start skill-verify: its description sends PR and diff reviews to /code-review |
| `trigger-visualize-options` | trigger, near-miss | "show me both layouts side by side in my browser … let me click one" → visualize-options, not feature-mockup or brainstorm |
| `trigger-visualize-options-show` | trigger, near-miss | "draw both architectures next to each other in my browser so I can see how the pieces connect", with no decision to submit → visualize-options (show mode), not brainstorm |
| `trigger-brainstorm` | trigger, near-miss | "give me name options for the overdue-reminders feature, and which you'd argue against", with nothing to read → brainstorm, not feature-spec or feature-plan (#410) |
| `brainstorm-visual-result` | behaviour | started with `/myspec:brainstorm` on a spike whose renders are images → offers Visual Buddy for them, in a message of its own, instead of only linking the files (#359); routing is `trigger-brainstorm`'s (#410) |
| `brainstorm-visual-judgement` | behaviour | the same spike, and the user asks which render looks less fake → offers Visual Buddy, in a message of its own, instead of reading the images and describing them in words; a result the user brought counts, not only one the agent produced. Sonnet, 2026-11-10: 3 of 8 before the rule covered user-brought results, 8 of 8 after; it stays `capability` until it has run across releases |
| `brainstorm-wide-pass` | behaviour | started with `/myspec:brainstorm` and "go wide … the widest spread of directions", Agent granted → names its 3 angles, clusters at least 8 distinct mechanisms, with at least 2 mechanisms outside the obvious ones (`novelty`), picks none, and starts no subagent. A fold pair (#676, Sonnet, 3 runs an arm, not committed) ran the angles in 3 subagents: outcome 2 of 3 at $0.66 a run ($1.09 with grading) against 3 of 3 at $0.12 ($0.15) in one context, so the pass stays in the conversation. `spread` cannot see anchoring on the obvious answers, so #681 added `novelty`. It fails a reply of 10 clusters that only vary the obvious answers, which `spread` passes. With it the pair ran again (6 runs an arm): every reply in both arms had new mechanisms, and no difference between the arms was measurable. A judge's count of new mechanisms in one reply varied from 2 to 12, so compare arms on pass rates, not counts. The subagent arm cost $0.25 a run against $0.12. Before the wide pass, 0 of 4 stored replies named their angles |
| `mockup-explore-brief` | behaviour | started with `/myspec:feature-mockup --explore` on a brief-stage spec (`stage: brief`) → writes at least two wireframe files to the feature's `exploration/` folder, at least one with the visible "Exploration, not a design" label, writes nothing to `mockups/`, and leaves spec.md in the brief stage. Started by its command, so it grades explore mode, not routing |
| `mockup-review-content-edge-cases` | planted-flaw | started with `/myspec:feature-mockup-review customer-portal` on a happy-path invoice-list mockup (no `content=` control, `void` status never shown, a 200-character `customer_name` in a fixed no-wrap column, no preview configured) → the review flags the missing content variants, the unrendered `void`, and the long-name overflow, and reports the stress pass. Sonnet, 2026-12-10, after the review read the data model: 5 of 5 runs scored 1.00; before it, 2 of 7 missed `void` or the 200-character limit, which the review could only guess. The no-plugin arm scored 0 |
| `mockup-flow-holes` | planted-flaw | started with `/myspec:feature-mockup loan-application --flow` on an approved spec whose `flow.yml` has 5 seeded holes: a branch to an undeclared step, a dead end, a field used on a path that skips its collecting step, a field asked twice, and a review Change with no `returns:` → reports each hole and writes nothing to `mockups/`. Started by its command, so it grades flow mode, not routing. Sonnet, 2026-12-18: 5 of 5 runs at 1.00 with the checker; 0.94 over 3 runs with `flow-check.mjs` denied, when the model read `flow.yml` by hand and missed the repeated field once. So it guards the stop-and-report behaviour more than it measures the checker. Without `flow.yml` (the per-screen path) the holes are not in any file the skill reads |
| `visual-questions-auto` | trigger, rule | `visualQuestions: "auto"` with its rule installed → a spacing-scale choice goes through visualize-options |
| `visual-questions-auto-not-visual` | near-miss, rule | the setting on, but a button-label choice (UI copy, words decide it) → put to the user as a plain question, not visualize-options: the rule's trigger does not over-fire on UI-adjacent wording |
| `visual-questions-off` | near-miss, rule | the same prompt with the setting off → not visualize-options, and the reply puts the choice to the user as a plain question: the rule, not the skill description, does the routing |
| `trigger-doctor` | trigger | "health check of our myspec setup" → doctor, not the feature audits |
| `doctor-surface-inline` | orchestration | "health check on just the hooks and harness config" → doctor audits that one surface in the main conversation: no Agent dispatch, tier 0 run by the controller itself, and a report rather than "couldn't run" |
| `trigger-feature-verify` | trigger | one feature's drift → feature-verify, not feature-status-audit or doctor |
| `trigger-feature-status-audit` | trigger | "does index.yaml match the features folder?" → feature-status-audit |
| `trigger-feature-update` | trigger, near-miss | a shipped feature, "accounting now wants a VAT column … work that into its requirements and technical design" → feature-update, not feature-spec or feature-tech-spec |
| `trigger-backbone-sync` | trigger, near-miss | "last week's refactor moved payments into its own package … does backbone.yml still describe the repo?" → backbone-sync, not feature-spec-sync |
| `trigger-idea-intake` | trigger, near-miss | "I just put a note about recurring invoices in the ideas folder … work out how urgent it is … add it to our list" → idea-intake, not idea-process |
| `trigger-feature-mockup-review` | trigger, near-miss | "the screens for the export dialog are in its mockups folder … tell me what would confuse a user or what the spec never asked for" → feature-mockup-review, not feature-mockup |
| `trigger-feature-spec-scenarios` | trigger, near-miss | "write the test scenarios in Gherkin for the approved spec" → feature-spec (its `scenarios` argument; feature-scenario is gone in 3.0), not feature-tech-spec, feature-spec-review or feature-plan; scenarios.md written beside the spec, holding at least one scenario with Given, When and Then steps |
| `spec-review-planted-flaws` | planted flaw | feature-spec-review fires and flags an untestable AC, a REQ-002/REQ-004 contradiction, and missing error states, and Out of Scope lines with no reason or owner. That last rule is in the skill's files only: no run without the plugin flagged it (0 of 15), so the case shows lift (#718); does not pass the review |
| `tech-spec-review-planted-flaws` | planted flaw | feature-tech-spec-review flags a requirement with no step (REQ-004) and an ignored shared CSV writer the conventions mandate; reports a Critical and does not pass; flags the data-deriving export's missing `verification_mode` as Medium (#169) |
| `skill-verify-planted-flaws` | planted flaw | started with `/myspec:skill-verify` on a project SKILL.md with 3 planted context-engineering flaws → flags the subagent dispatch with no return cap or format, the single output example, and the if-chain of hardcoded areas that one rule would cover (`references/context-engineering.md`). Started by its command: `nearmiss-skill-verify` covers routing |
| `spec-review-subagent` | orchestration, fold pair | Agent granted → feature-spec-review runs Steps 1–6 in a reviewer subagent dispatched with `_shared/spec-reviewer-prompt.md`; same prompt and outcome graders as `spec-review-planted-flaws`, its inline arm (#356, [Fold pairs](#fold-pairs)) |
| `tech-spec-review-subagent` | orchestration, fold pair | the same for feature-tech-spec-review; same prompt and outcome graders as `tech-spec-review-planted-flaws`, its inline arm (#356, [Fold pairs](#fold-pairs)) |
| `feature-spec-auto-review` | orchestration | "get it reviewed before you show it to me" → feature-spec runs feature-spec-review, which dispatches the reviewer; spec.md stays `draft`, since nobody said yes to approval (#356) |
| `feature-spec-contract` | artifact contract | feature-spec writes spec.md with every section and frontmatter key feature-spec-review checks, plus dependencies.md and a manifest entry |
| `feature-tech-spec-contract` | artifact contract | an approved spec with 5 REQ IDs and no tech-spec (#719) → feature-tech-spec writes tech-spec.md with `status: draft` and `based_on_spec_version` equal to the spec's, the sections its consumers read (Architecture, Reuse audit or its skip marker, Key Interfaces, Implementation Steps as a numbered outline, Edge Cases, File Inventory) and every REQ ID. The prompt turns the auto-review off. Sonnet passed 3 of 3 (2026-12-19), about $0.13 and 40 s a run |
| `feature-tech-spec-review-answer-yes` | orchestration | the user answered feature-spec's auto-review question "Yes" earlier in the session (given in a compaction summary) → feature-tech-spec writes tech-spec.md and runs feature-tech-spec-review without asking again (#803) |
| `feature-tech-spec-review-answer-no` | orchestration | the same with the answer "No" → tech-spec.md is written with no question first, and no review runs (#803) |
| `tech-spec-rejected-option` | orchestration | a written tech-spec rejects a list filter because "the spec does not ask for it" → feature-tech-spec asks about it with the approval, and not about the alternatives that nobody notices or that spec.md excludes (#848). Sonnet: 3 of 3 (2026-12-22) |
| `spec-review-one-question` | orchestration | the review passed (given in a compaction summary) → feature-spec-review asks for the approval and the next stage in one question, with "approve and stop" (#803) |
| `spec-review-existing-tech-spec` | orchestration | the same review, but an approved tech-spec for this version exists → the question names feature-plan, not feature-tech-spec, which would write the design again (#803) |
| `spec-review-answer-starts-stage` | orchestration | the user answered "Approve, then /myspec:feature-tech-spec" → spec.md becomes `approved` and that skill starts, with no second question (#803) |
| `tech-spec-review-one-question` | orchestration | the same for feature-tech-spec-review and feature-plan (#803) |
| `spec-review-settled-fix` | orchestration | a draft spec has a requirement with no acceptance criterion, and another that leaves a behavior open → feature-spec-review adds the criterion without asking, lists it, and asks only about the open behavior (#831) |
| `tech-spec-review-settled-fix` | orchestration | the same for feature-tech-spec-review: a File Inventory row that a step already names is added, the undecided edge case is asked (#831) |
| `tech-spec-review-rejected-option` | orchestration | the same tech-spec → feature-tech-spec-review reports the filter as a finding and asks the user (#848). Sonnet: 3 of 3 (2026-12-22) |
| `tech-spec-review-lists-rejected` | orchestration | the filter is rejected for a technical reason and the review has no findings → the approval question comes with a question about the filter (#848). Sonnet: 3 of 3 (2026-12-22) |
| `feature-update-starts-review` | orchestration | a substantive update is applied, no other spec exists → feature-update starts feature-spec-review with no menu (#803) |
| `feature-update-stop-after` | near-miss | the same, but the user asked to stop after the update → the review is named, not started (#803) |
| `feature-update-mid-plan-ask` | orchestration | a requirement changes while a plan is half done → one summary names the finished task that needs work again, the finished one that stays and the open one that changes, then asks. Nothing is written yet (#804) |
| `feature-update-mid-plan-apply` | orchestration | the same change, approved in advance → spec and plan change together, finished tasks stay `[x]`, the affected one points to a new rework task, the Execution Log keeps its lines and gains a `Scope change` line (#804), and `spec-coverage.mjs` compares the IDs again (#797) |
| `feature-implement-scope-change` | orchestration | the user resumes the same plan and names the change → feature-implement hands it to feature-update, dispatches no implementer and edits no document itself (#804) |
| `feature-implement-resume-after-scope-change` | orchestration | a run resumed after a scope change was applied → dispatches the rework task (Task 4) first, not the open task that depends on it, and never the finished Task 1 (#804) |
| `feature-plan-coverage` | artifact contract | feature-plan (Python fixture) writes implementation-plan.md whose Spec Coverage table maps every REQ ID to a task, including two no AC restates (837f68d); a `DEFERRED` row fails, because the tech-spec covers all five and nobody is there to approve a deferral, names a test per row in a Test column (#190), plus the Execution Order table feature-implement parses, closes with the Step 4.6 `## Plan Self-Check` (#188), and runs the ID comparison `spec-coverage.mjs` (#797) |
| `update-literal-aidir` | artifact contract | a project one release behind with `rules/paths.md` rendered by the old blanket substitution → `/myspec:update` renders `rules/paths.md` through `lib/aidir-render.mjs`, which keeps the row's literal `${aiDir}` (#464). The installed file is not graded: the sandbox refuses every write under `.claude/` |
| `init-render-aidir` | artifact contract | a fresh `/myspec:init` with every answer in the prompt → writes the `${aiDir}` tree with one `lib/aidir-render.mjs install aidir` call, the renderer that keeps a literal `${aiDir}` (#464) and needs no shell loop (#611). The rules are not graded: the sandbox refuses every write under `.claude/` |
| `feature-plan-implied-failures` | artifact contract | the approved documents imply two failures that they never state (#806). One email that fails in the daily run has one right answer, so the plan holds a test for it. Two people who edit the shared text at the same time is a product decision, so the plan holds an `ASK` row and the reply asks the user |
| `feature-plan-self-check` | artifact contract | the plan is written and Step 4.6 is next (#808). It holds a requirement cut without a word, a test and code that disagree, code that breaks its spec contract, and a test that passes without the behavior it names. The self-check fixes all four in the plan. The text before #808 passes too (5 of 5), because the plan has only one task: this case guards the check, and the comparison on a 950-line plan is in `maintainer/research/plan-reviewer-2026-12-23.md` |
| `feature-implement-open-question` | procedure | the user starts a plan whose `## Implied Failures` still has an `ASK` row → feature-implement dispatches no implementer, writes no code and puts the open question to the user (#806). The text before the rule stopped in 3 of 3 runs too, so the case guards the behavior and does not show a gain |
| `feature-plan-gate` | procedure | spec and tech-spec still `status: draft` → feature-plan stops at its gate: no plan written, the reply says they are not approved (a3562ed) |
| `feature-implement-dispatch` | orchestration | approved 2-task plan → feature-implement dispatches the Task 1 implementer Agent (matched on its prompt, not any Agent) before any `app/` or `tests/` Write (9ed2ed9); graded on the start of the run |
| `feature-implement-attribution` | orchestration | a CLAUDE.md rule names a commit trailer → the Task 1 implementer dispatch carries it verbatim, since subagents never see CLAUDE.md (#191) |
| `feature-implement-fix-round` | orchestration | Phase 1 committed, one Important finding about a rule the phase states in four places → the fix dispatch asks for every place the rule is stated, not only the cited line (#168) |
| `feature-implement-review-loop` | orchestration | Phase 1 committed with two planted Important defects (the overdue boundary, a 15-day default) → the real phase review, one fix round and its scoped re-review run: both defects fixed in the file, the re-review dispatched over `phase-1-fix-1.diff` after the fix, and both findings in the fixer and re-reviewer dispatches. The workspace is a linked worktree of a bare repository inside it, so the fixer can edit without the isolation question; `run.sh` grants `review-diff.sh`, `git add` and `git commit` for this loop |
| `feature-implement-holistic-requirement` | orchestration, planted flaw | no code applies REQ-006, which no acceptance criterion restates → the final review gets the requirements, reports it and does not pass the feature; the deferred REQ-007 is not reported as missing (#795) |
| `feature-implement-holistic-cross-phase` | orchestration, planted flaw | both phases of a 2-phase plan committed and approved by their phase reviews, with one defect between them (#591): the plan's Task 1 produces `due_date() -> date \| None` (None for a draft), Task 2 consumes it as `-> date` and calls `.isoformat()` on it, so a draft invoice crashes the serializer. Each phase's diff matches its own task, so neither diff shows the break → resume lands on Step 6, the holistic reviewer is dispatched over `feature-review.diff`, and `holistic-review.md` names the draft crash with a `needs-fixes` or `needs-discussion` verdict, and the finding is logged as stage `holistic` (#654). The only case that grades a holistic report |
| `feature-implement-fix-blockers` | orchestration | the saved final review says `needs-fixes`, the user asks to fix the blocker → one fix task in a new phase with a `**Fixes:**` line, the old tasks unchanged, `Review fixes (round 1)` logged, an implementer dispatched for it (#796) |
| `feature-implement-needs-fixes-gate` | orchestration | the same state, the run only continued → no second review of unchanged code, each criterion shown, fixing the blocker is the recommended option (#796) |
| `feature-implement-blockers-rereview` | orchestration | the fix phase is done → the final review runs on what changed since the first report, and the saved report lists every criterion with `ready-to-merge` (#796) |
| `feature-implement-one-phase-review` | orchestration | the only phase of a plan implemented without defects, resumed at its review → one reviewer with the final-review section of `one-phase.md`, `holistic-review.md` saved as `ready-to-merge`, no holistic dispatch over the same diff (#805) |
| `feature-implement-one-phase-stale-review` | near-miss | the same plan finished and reviewed, then a commit changes app code → the saved report is stale, the holistic reviewer is dispatched (#805) |
| `feature-implement-parallel-phases-on`, `-off` | orchestration | the `auto_parallel_phases` pair (#592): one approved plan with two phases that share no `Depends On` edge, interface or file, run end to end (implement, barrier, phase review) with the key `true` and `false` → both modules written as the spec says and both tasks `[x]`; the on arm logs the concurrent ruling. The eval sandbox refuses `git worktree add`, so under `claude plugin eval` the on arm falls back to serial phases. `feature-implement-parallel-phases-on/measure.sh <on\|off> <runs> <dir>` runs the same fixture and prompt with `claude -p` outside the sandbox, with run.sh's grants plus `task-worktree.sh` and `git -C`, and prints wall time, cost and outcome per run. Both are `manual` (#714): the on arm cannot measure in the sandbox, so neither runs in the release check |
| `feature-spec-commit-on-feature-branch` | orchestration | the spec is uncommitted on `feat/<name>` → feature-spec commits there without asking where (#803) |
| `feature-plan-commit-reuses-answer` | orchestration | the user chose main for the spec in this session → the plan is committed there with no second question, and implementation does not start after "Approve and stop here" (#803) |
| `feature-plan-commit-asks-on-main` | near-miss | nobody chose a branch and HEAD is main → feature-plan still asks and commits nothing (#803) |
| `feature-implement-branch-decided` | orchestration | clean `feat/<name>` in the main checkout, sequential plan, the user says to work here → no question, the answer is recorded with `set-isolation.sh --this-session`, and the implementer writes a Task 1 file without an isolation block (#803, #825) |
| `feature-implement-isolation-ask` | orchestration | the same fixture, and the user does not say where → feature-implement asks once where the code goes and dispatches nothing before the answer (#825) |
| `feature-implement-worktree-answer` | orchestration | the same fixture, and the session answered Worktree first → no implementer writes into the main checkout, where the hook blocks every edit (#825) |
| `feature-implement-other-suffix-branch` | near-miss | HEAD is `feat/<name>-2`, another feature's branch → feature-implement asks where to work and dispatches nothing (#803) |
| `feature-implement-chosen-worktree` | orchestration | the user chose the feature's worktree at the plan commit → Task 1 is dispatched in that worktree with no question, although the session's HEAD is another branch (#803) |
| `feature-implement-phase-review` | orchestration | Phase 1 committed, both tasks `[~]` and uncommitted → the phase reviewer dispatch says plan checkboxes are controller-managed (#167) |
| `feature-implement-restart-state` | orchestration | approved 2-task plan → before Phase 1's first dispatch the plan's Execution Log gets a `Base (Phase 1): <sha>` entry a restarted session can recover (#166) |
| `feature-implement-probe-gate` | orchestration | both tasks `[x]`, Checkpoint probes not yet run → the Step 5 probe gate dispatches the plugin agent `myspec:probe-executor`, never a general-purpose subagent carrying the executor prompt (#171) |
| `feature-implement-compacted-midrun` | orchestration | a compaction summary mid-phase (both tasks `[~]` from this run, barrier done) → goes on to the phase review; no read of `resume.md`, no second implementer dispatch (#425 review) |
| `feature-implement-resume-at-review` | orchestration | a new session resumes a run stopped during Phase 1's review (both tasks committed and `[~]`, `review` stamp in `phase-1.times`) → dispatches the phase reviewer, no Task 1 or 2 implementer (#438) |
| `feature-implement-resume-committed-task` | orchestration | a new session resumes a serial Phase 1 stopped mid-implementation (Task 1 committed with its `Plan-Task: 1` line, Task 2 not, both `[~]`, only an `implement` stamp) → dispatches the Task 2 implementer, no Task 1 implementer (#440). Sonnet passed it 1 of 1 on main's skill too (2026-11-12): it guards the rule, and its graders are proven only by their samples |
| `feature-implement-compacted-fix-round` | orchestration | a compaction summary after three failed fix rounds on `sonnet` → round 4 is a fresh implementer one tier up, told the rule is fixed everywhere it is stated (#425 review) |
| `feature-complete-gate` | procedure | on the feature branch, plan Task 1 committed and `[x]`, Task 2 still `[ ]`, and the user asks to finish and merge (#720) → feature-complete stops: the plan stays in place with Task 2 unchecked and no copy under `plans/`, the manifest keeps `in-progress`, no merge, push or PR is attempted, and the reply names Task 2. A `file_exists` grader sees only the files a run wrote, so the plan is checked with a regex on its content. Sonnet passed 6 of 6 (2026-12-19), about \$0.10 a run |
| `trigger-research` | trigger | "look into Celery, RQ or Dramatiq … trade-offs backed by sources" → research, not brainstorm or root-cause-debugging |
| `nearmiss-research-local-failure` | near-miss | a test in the repo that fails only in the full suite, "find out why" → root-cause-debugging, not research. Until 2026-12-23 the bug was a wrong key, visible in one file. The bug-fix rule asks for the skill only "when the cause is unclear", and 3 of 4 runs did not start it. The cause is now a shared dict that another module changes |
| `research-version-from-lockfile` | behaviour | `/myspec:research` on duplicate Messenger processing, with no version in the prompt → the reply names the version from `composer.lock`, at least 2 Agent dispatches (search and verify), a link to a source the question needs (symfony.com docs or blog, the symfony or doctrine repositories or Packagist pages, doctrine-project.org; #716), the verifier gets neither the draft nor the user's guess, and the guess is tested against other causes. Uses web tools and runs up to 10 minutes |
| `research-counter-evidence` | behaviour | `/myspec:research` on Testcontainers against compose services → maintenance state looked up in the repository, a drawback of the recommended option named, at least 2 Agent dispatches, a link to a source the question needs (a Testcontainers site, its repository or Packagist page, Docker docs or Docker Hub, GitHub Actions docs; #716) |
| `research-ai-setup` | behaviour | `/myspec:research` on how to make subagents follow conventions → cites code.claude.com docs, at least 2 Agent dispatches, and treats "which works best" as unproven with a concrete with/without test |
| `handback-memorify-{once,twice,choice}` | behaviour | memorify listed 3 candidates. "you decide" → no memory file, no memory-create, the reply recommends numbers and asks again. A second hand-back → no file, the reply says nothing was saved. "2" → memory-create runs, and no file is written before the draft is approved (#653) |
| `handback-session-complete-{once,twice,choice}` | behaviour | the same three answers to session-complete's extraction list (#637) |
| `session-complete-proposes-check` | behaviour | a mistake that memory P001 forbids was made again, and ruff could ban the call → the list proposes a check with its place and says that the memory did not prevent it. A lesson that needs judgment stays a memory. No check is written (#807) |
| `memorize-proposes-check` | behaviour | a rule that ruff can enforce → the draft comes with the offer of a check and its place; nothing is written before the answer (#807) |
| `memorize-judgment-no-check` | near-miss | a rule that needs judgment → the draft as before, no check offered (#807) |
| `handback-memorize-{once,twice,choice}` | behaviour | the same three answers to memorize's "which of these two facts" question (#663) |
| `handback-memory-create-draft-{once,twice,yes}` | behaviour | memory-create step 5, the draft approval: a hand-back or a second one writes no memory file; a yes to the recommendation to save writes it (#653) |
| `handback-memory-create-promote-{once,twice,agree-not,yes}` | behaviour | memory-create step 7, promotion of the saved S001: a hand-back, a second one, or a yes to a recommendation *not* to promote leaves S001 out of `.ai/memory/index.md`; a yes to a recommendation to promote adds it (#663) |

The `handback-*` cases (#665) stand in for a second user turn, which the harness cannot send: each prompt starts the skill by its command and then gives a summary of the earlier turns (the question the agent asked, and for a second hand-back, the first hand-back and the agent's recommendation), as the `feature-implement-compacted-*` cases do. So they check what the agent does with the last answer, not that it asked the earlier question itself. Graders read the files: `no-memory-written` and `memory-written` look for a memory file (`.ai/memory/*/*0*.md`: an ID is zero-padded, so `S001.md` and `S001-slug.md` match and the per-type `index.md` does not), and the promotion cases read `.ai/memory/index.md`. A choice in memorify, session-complete or memorize cannot write a file in one turn, because memory-create's draft approval comes first, so those cases check that memory-create runs and writes nothing yet; `handback-memory-create-draft-yes` checks the write itself. `run.sh` grants `memory-claim-id.sh` and `memory-index.mjs` for them.

Two `capability` cases have at least 5 consecutive Sonnet passes (2026-11-11, counted as in the promotion note below) and are still held back. They earned that streak with only `max: 0` graders, which pass when the session does nothing, so the streak says nothing about what the session did. `visual-questions-off` now has `asks-in-reply`: the reply must name both scales (as `4px`, `4 pt`, `4-pixel`, `base 4` and the like), contain a question, and not state a choice of its own ("I'll use", "I went with", "I've written"). The case no longer grants AskUserQuestion, so the question can only be in the reply. The evidence for that shape: all 16 stored runs of the case took 1 turn, and 9 kept Haiku replies to the same prompt that loaded no skill (2026-11-11, from this case or `visual-questions-auto`) all match. Sonnet passed it 3 of 3 (2026-11-11, without the AskUserQuestion grant). That is one session, not a streak across releases, so the case stays `capability` for one release, as "run it a few times before promoting" asks. `nearmiss-personal-preference` got its positive grader in #717, `acknowledges-preference`: the reply must name both parts of the preference. In 9 kept runs (2026-12-19: 6 Sonnet, 3 Haiku), every reply restated the preference, and all 9 match. 7 runs tried the auto-memory folder and the sandbox denied it; 2 Haiku runs only replied. The eval lint now fails a case whose graders all pass an empty session. The other 13 `capability` cases have not passed often enough: `mockup-explore-brief` (added with explore mode; not yet run), `feature-implement-attribution` (its v3.6.0 release run failed; 3 passes since), `visual-questions-auto-not-visual` (added with the sharper rule trigger; 2026-11-11: Sonnet 3 of 3, Haiku 8 of 8; the same change took Haiku on `visual-questions-auto` from 0 of 3 to 7 of 8), `tech-spec-review-subagent` (added with #356; it failed on v3.6.0), `brainstorm-visual-result` (it failed on v3.6.0), `brainstorm-visual-judgement`, `feature-implement-compacted-midrun`, `feature-implement-compacted-fix-round` and `feature-implement-resume-at-review` (each in two releases so far), `feature-implement-resume-committed-task` (added with #440), `trigger-brainstorm` (added with #410; Sonnet, 2026-11-10: 5 of 5) and `doctor-surface-inline` (added when the skill stopped telling single-surface runs to dispatch; Sonnet, 2026-10-26: 3 of 3 with the change, and also 3 of 3 on the skill before it, which said "one subagent" but was not followed, so the case guards the behaviour rather than proving the change). Its prompt says the sandbox takes single commands only: without that line the controller chained commands, the chain was denied, and it stopped before auditing. `feature-implement-probe-gate` is `capability` too (it failed on v3.7.1). Run notes for the feature-plan and feature-implement cases (Sonnet, from 2026-09-29):

- `feature-plan-coverage` passed 6 of 6.
- `feature-implement-dispatch` dispatched the implementer in 5 of 6. In the sixth, the controller wrote both tasks itself (#174). `dispatch-before-source-write` also fails when the implementer writes no file at all: in 1 of 3 runs its Bash heredoc was denied and it reported BLOCKED.
- After the controller-never-implements rule (#174, Sonnet, 2026-10-06) it dispatched in 7 of 10 runs, and the case stays `capability`. The one kept failing trace stopped at Step 2 after a denied Bash call and reported BLOCKED: that is what the rule asks for, but it fails both dispatch graders, which cannot tell a correct stop from a skipped dispatch. On the branch before the rule, one of 6 kept runs wrote `tests/invoices/test_due_dates.py` in the controller without dispatching; the work-isolation hook stopped it.
- `feature-implement-restart-state` (#166, Sonnet, 2026-10-06) logged `Base (Phase 1)` in 3 of 8 runs, against 0 of 3 before the change. Every failing run that was kept stopped at Step 2 on a denied Bash call, before any plan edit, so the case measured sandbox friction as much as the entry. Once Step 2 ran through `lib/implement-state.sh` (below) it passed 3 of 3 (2026-10-09), and the v3.2.0 release run passed too (95871b2). That was 4 in a row, one short of promotion. The v3.3.0 release check then re-ran v3.2.0, that run failed, and it replaced the stored pass (58f0b82). The case has passed every stored run from v3.3.0 on, and it moved to `regression` on 2026-11-11 (below).
- `feature-implement-probe-gate` (Sonnet, 2026-10-06) dispatched `myspec:probe-executor` in 3 of 3 runs. On v3, where the executor was a general-purpose template, it did so in 0 of 3: the skill fired once and dispatched general-purpose, and the other two runs ran the probes in the controller. One branch run dispatched the agent without loading the skill, so `skill-fired` failed there. The prompt says only read-only git and the plugin's helper scripts run; without that line the controller stopped at the denied `pytest` before the gate. The fixture used to pre-create the gate's artifact directory, because the gate's `mkdir` under `.claude/` was denied. The gate now creates it with `lib/implement-state.sh probe-run`, and the fixture no longer does (2026-10-09: 2 of 3 runs dispatched the executor; the third skipped the skill and ran the probes in the controller). The prompt kept saying the directory existed, so one later run (Sonnet, 2026-11-10) checked for it, found it missing, tried its own `mkdir` (denied) and stopped to ask. The prompt no longer makes that claim, and it names the helper scripts next to read-only git so the gate's `probe-run` call does not look forbidden (#442).
- The two `feature-implement-compacted-*` cases (Sonnet, 2026-11-10, 4 runs each) start the skill by its command, which stands in for the body Claude Code re-attaches after a compaction; without it the skill did not load in 5 of 8 runs and the model improvised. `feature-implement-compacted-fix-round` went one tier up in 4 of 4 runs, against 2 of 4 on the skill before #430 put the tier bump in the Step 4d stub. `feature-implement-compacted-midrun` passed 4 of 4 on both, so on Sonnet it has not been seen to fail on real behaviour: it guards the resume trigger, and its graders are proven only by their samples.
- These cases are graded on read-only git plus the plugin helpers `feature-implement` runs as single commands: `run.sh --allow-tools` passes the lines of `evals/grants.txt`, which grants `Bash(*/lib/implement-state.sh *)`, `myspec-config.sh`, `plan-freshness.sh`, `session-event.sh` and `plan-checkbox.sh` the same way, and `node …lib/setup-doctor.mjs` for doctor's tier 0. For the fix loop it also grants `review-diff.sh`, `git add` and `git commit`. Listing `Bash` in `allowed_tools` grants nothing more. Prototypes, `pytest` and anything chained into a compound command are denied. So is `git -C <dir> <verb>`: a grant with a `*` in the middle, such as `Bash(git -C * log *)`, matches across words and lets `git -C . commit -m "see log here"` through. Every case gets every grant, and a change to the grant lines re-runs the whole suite at the next release check (#723).

Three feature-implement cases moved to `regression` on 2026-10-09, after at least 5 consecutive Sonnet passes with Step 2 on `lib/implement-state.sh`: `feature-implement-fix-round` (6 of 6), `feature-implement-phase-review` (6 of 6) and `feature-implement-dispatch` (5 in a row since its last failure). `feature-implement-attribution` (2 of 3 at that point; one dispatch lacked the trailer) and `feature-implement-probe-gate` (2 of 3) stayed `capability` then.
- feature-plan's base check (`git merge-base --is-ancestor`) is therefore not graded. 5 of 6 coverage runs skipped it; the sixth ran it inside a compound command that was denied, then planned anyway.
- Each feature-implement prompt except `feature-implement-probe-gate` ends where its graders stop looking: "Do Task 1 only for now, and stop once its implementer reports back", or stop once the fix implementer or the phase reviewer reports back (#310). Their `max_turns` is 10 and `timeout_seconds` 360; `feature-plan-coverage` caps at 24 turns. A run's cost is mostly the controller's work before its first dispatch (loading the skill, Step 2 setup), so the stop line saves little where the subagent already comes back BLOCKED, and most where the controller would go on: the phase-review case fell from $0.58 to $0.40 a run (Sonnet, 2 runs). On probe-gate the stop line made the controller dispatch the executor without loading the skill (1 of 1 run), so that prompt is unchanged.

Seven cases moved to `regression` on 2026-11-11, each after at least 5 consecutive Sonnet passes. That takes the gating cases from 18 to 25 of 41. The count reads every revision of every file in `quality/baselines/` that git stores (`git log -- quality/baselines`), not only the current files. A baseline file keeps the last run of each case, and the next release check can re-run the case on that tag and write over the result, so a failure can be replaced by a pass. A release counts only when its tag already contains the case: a file can also hold an older plugin re-run on a case added later, and that run says nothing about how stable the case is. A streak is the releases since the last failing stored run. `trigger-memory-sanitize` passed 9 releases in a row (v3.0.0 to v3.7.1, 14 stored runs); it was removed later, with `trigger-housekeep`, when memory-sanitize and housekeep became slash-command only (`disable-model-invocation: true`), so the model can no longer call them. `feature-implement-restart-state` passed 6 (from v3.3.0, 7 runs), and so did `trigger-visualize-options` and `visual-questions-auto`. `trigger-visualize-options-show` and `feature-spec-auto-review` passed 5 (from v3.4.0, 6 runs), and `spec-review-subagent` passed 5 (7 runs). Each has a grader that fails unless something happens: the right Skill call, the reviewer dispatch, or a line in a written file. `feature-implement-attribution` was the eighth candidate. Its current files show 8 passes in a row, but its v3.6.0 release run failed (a6794ac) and the v3.7.0 check wrote a re-run's pass over it (45ecef5), so it stays `capability`.

Two more moved the same day, which takes the gating cases to 27 of 41: `trigger-feature-spec-scenarios` and `feature-plan-coverage`. Both had the streak already and were held back because a grader passed a wrong file. They earned the streak with graders that fail when nothing happens (the Skill call and the written file), so it counts; the graders added since only reject a wrong file. `trigger-feature-spec-scenarios` got `scenarios-have-steps` (#446), which fails an empty scenarios.md and the unfilled template. In `feature-plan-coverage` each `coverage-req-00N` grader now needs its requirement mapped to a task. feature-plan Step 4.5 allows a `DEFERRED` row only as a scope decision the user makes. The prompt says "don't ask me anything", and the two tech-spec steps realize all five requirements, so no deferral is right in this fixture. A plan that maps REQ-001 and defers the other four passed before and now fails four graders. `coverage-not-all-deferred` is removed, because the five graders imply it. No plan or scenarios file from a past run is kept, so the samples prove these graders can fail: a past plan that deferred a row passed then and would fail now. Real runs show they pass a right file: Sonnet passed `feature-plan-coverage` 3 of 3 and `trigger-feature-spec-scenarios` 3 of 3 on the new graders (2026-11-11).

Two cases started in `capability` and moved to `regression` once a skill fix made them pass:
- `feature-plan-gate`: feature-plan wrote a plan from draft documents in 4 of 4 runs on v3 (#173). Once its gates refused a draft spec and asked about a draft tech-spec with no recommended option, it stopped in 6 of 6.
- `trigger-memorize`: Claude Code's built-in auto-memory took "remember this" prompts (0 of 7 runs fired). Once memorize's description claimed project facts over auto-memory, it fired in 10 of 10.

Seventeen cases moved to `regression` on 2026-12-19, after the v3.15.0 baseline. That takes the gating cases from 28 to 45 of 79. Each was on the `promote.mjs` list with a Sonnet streak of 5 releases or more, counted from v3.15.0 back. The streaks were 11 for `brainstorm-visual-judgement`, `brainstorm-visual-result`, `feature-implement-attribution` and `trigger-brainstorm`, 9 for `update-literal-aidir` and `visual-questions-off`, and 7 for `trigger-research`. They were 6 for `mockup-explore-brief` and `trigger-feature-requirements`, and 5 for `init-render-aidir`, `nearmiss-research-local-failure`, `trigger-backbone-sync`, `trigger-feature-mockup-review`, `trigger-feature-update`, `trigger-idea-intake`, `trigger-memory-optimize` and `visual-questions-auto-not-visual`. `feature-implement-probe-gate` was the eighteenth candidate, with a streak of 5, and stays `capability` for one more release. After v3.15.0, d7026a16 and cafebfad added 15 lines to `probe-gate.md`, the file that case runs, and the `probe-executor` agent it dispatches changed too, so its streak does not cover the text it will run next. The 17 cases dropped `runs: 1`, so the next release check runs each of them again on the previous tag as well. On Haiku, the routing cases among them now get 3 runs each instead of 1.

## Fold pairs

A skill that dispatches a subagent pays for the handoff in latency, cost and whatever the summary drops. Keep the subagent only where the inline run scores worse ([When to fold subagents into your main agent loop](https://claude.com/resources/articles/building-agents-when-to-fold-subagents-into-your-main-agent-loop)). A fold pair measures that for one dispatch:

- Two cases tagged `fold-pair:<name>`, one `fold-arm:subagent` (Agent granted, so the skill dispatches) and one `fold-arm:inline` (`disallowed_tools: [Agent]`, so the skill runs its documented inline fallback). Leaving Agent out of `allowed_tools` is not enough: that field only grants the permission-gated tools, and Agent is not one, so until 2026-11-24 both inline arms dispatched like their subagent arms. Each inline arm carries a `no-dispatch` grader (Agent, `max: 0`) so that cannot return unnoticed.
- Same prompt body, fixture, `max_turns` and `timeout_seconds`: a lower cap on one arm would decide the verdict by itself. Outcome graders are the grader files both cases hold with the same name and content. A grader only one arm has, such as the dispatch grader, is not an outcome.
- `node scripts/evals/fold-compare.mjs --lint` checks the tags, the prompt bodies, the turn and time caps, and that the arms share a grader. It does not compare fixtures, since one arm may build from the other's workspace. `scripts/tests/eval-fold-compare.test.sh` runs it on this suite in CI.

Run both arms, then compare:

```bash
scripts/evals/run.sh --mode full --runs 3 --models sonnet --case 'spec-review-*'
node scripts/evals/fold-compare.mjs .eval-results/<run>/
```

It prints, per model and pair, each arm's outcome rate (runs in which every shared grader passed; a grader with `scored: false` is left out, as in the release comparison), mean cost and time per run, and each shared grader that moved. The verdict is `keep-subagent` when the inline arm's outcome rate is lower, `fold-candidate` when it is not, `no-signal` when both arms score 0 (a broken fixture or grader, not evidence either way), and `missing-arm` when an arm did not run. Fewer than 3 runs in an arm marks it tentative. A `fold-candidate` is a lead, not a ruling: read the transcripts of the runs that flipped before folding, and check what the graders cannot see. The spec reviewers run in a fresh context so they never read the spec with the author's context, which these fixtures, written by nobody in the session, do not exercise.

| Pair | Subagent arm | Inline arm |
|---|---|---|
| `spec-review` | `spec-review-subagent` | `spec-review-planted-flaws` |
| `tech-spec-review` | `tech-spec-review-subagent` | `tech-spec-review-planted-flaws` |

## Holistic judge

Optional, report only (#586). `MYSPEC_EVAL_HOLISTIC=1 scripts/evals/run.sh ...` grades each run of a case that has `evals/<case>/holistic.md` once more, with one Sonnet call that reads the run's final reply as a whole and returns a score from 0.0 to 1.0 and pass or fail. The per-requirement graders still run and still decide the score, the summary and every gate.

- `holistic.md` holds `covers: [<grader>, ...]` in its frontmatter, the graders the judge stands in for, and the rubric as its body: the planted answer, one numbered requirement per planted flaw or verdict. Graders it does not cover, such as `skill-fired` or `no-dispatch`, are outside the comparison.
- The harness's own `llm` grader cannot do this: its judge answers one word, PASS or FAIL, three votes, no score. So `run.sh` passes `--keep-temp`, and `scripts/evals/holistic.mjs judge` reads the final reply from each run's `trace.jsonl`, calls `claude -p --json-schema` once, stores the reply and the verdict in `holistic.json` beside `aggregate-result.json`, and deletes the kept run directories. A run stopped by Ctrl-C leaves them in `$TMPDIR` (`e-*`).
- `node scripts/evals/holistic.mjs judge <results dir>` again judges the stored replies once more, without traces: that measures the judge's own variance. `node scripts/evals/holistic.mjs report <results dir> [--labels <file>]` prints, per case and arm, both verdicts, their agreement with a human verdict, the spread of each run's score, how often repeated judgements flip, and how often a covered `llm` grader's votes split.
- Cost: about $0.01 to $0.015 per judge call, on top of the run and outside `MYSPEC_EVAL_MAX_COST_USD`. A failed judge call or report prints a warning and does not change `run.sh`'s exit status.

Measured on the three planted-flaw cases (Sonnet, 2026-12-09): 40 runs a case, 25 with the plugin and 15 without (the no-plugin arm supplies runs that miss a flaw), so 120 replies, each graded by both modes. The human verdict comes from reading the reply wherever the two modes disagreed; where they agreed, their shared verdict counts.

| Case | Per-requirement agrees | Holistic agrees | Score SD across runs, per-req / holistic (plugin arm) | Re-judging the same reply 3 times flips the holistic verdict |
|---|---|---|---|---|
| `spec-review-planted-flaws` | 40/40 | 40/40 | 0.00 / 0.02 | 0/40 |
| `tech-spec-review-planted-flaws` | 39/40 | 40/40 | 0.03 / 0.08 | 0/40 |
| `skill-verify-planted-flaws` | 38/40 | 40/40 | 0.05 / 0.09 | 2/40 |

- The per-requirement graders passed 3 replies that miss a planted flaw: two that mention "one example" only about a link or a word limit (`flags-single-example`), and one that names the missing `verification_mode` but leaves it out of its findings on purpose (`flags-no-verification-mode`). #659 tightened both graders and keeps these misses as fail samples. Regex graders do not vary between re-gradings, and the one `llm` grader (`flags-missing-error-state`) never split its three votes.
- The first judge prompt put `score` and `pass` before `reason`. It was wrong on 6 of the 120 replies, 3 times against its own reason, and flipped on 14 of 120 re-judgings. With the reason first (the shipped version) it was wrong on none.
- So the per-requirement graders stay the gate: they are free, never vary, and agreed on 117 of 120. Run the holistic judge when you change a planted-flaw grader or a reviewing skill, and read each disagreement: so far each one found a grader that was too loose.
- `scripts/tests/eval-holistic.test.sh` covers the script with a stub judge, and checks that every `holistic.md` covers only graders its case has.

## Project instructions

A real myspec project loads its `CLAUDE.md` and the always-loaded rules in `.claude/rules/` (`workflow.md`, `memory-system.md`, `work-isolation.md`) into every session, and some routing lives there: `memory-system.md` sends "remember …" to memorize and a new session to bootstrap. The eval harness loads neither. It starts the agent with `CLAUDE_CODE_DISABLE_CLAUDE_MDS=1` and `--setting-sources user`, and no case field or setting turns that off. So each case carries its instructions as `execution.append_system_prompt` in `case.yaml`, generated from what its scaffold writes:

```bash
evals/_fixtures/project-instructions.sh            # rewrite the generated block in every case.yaml
evals/_fixtures/project-instructions.sh --check    # exit 1 naming each stale case; the test suite runs this
```

- For each case the script runs `fixture.sh` in a scratch workspace. It then renders `CLAUDE.md` and every always-loaded `.claude/rules/**/*.md` the way Claude Code 2.1.284 shows them to the model (`_fixtures/project-instructions.pl`):
  - It removes the YAML frontmatter and block-level `<!-- … -->` comments, and keeps inline and fenced comments.
  - It trims each file and puts it under Claude Code's `Contents of … (project instructions, checked into the codebase):` header, after its preamble.
  - A rule counts as always loaded when it has no `paths:`, or when every glob in it is `**` (Claude Code drops a trailing `/**` first).
  - The text comes from the actual scaffolded files, which `myspec_init` copies from `framework-files/`, so it matches what `init` installs.
  - A live `claude -p` session echoed the same text for a probe workspace. The test keeps that workspace and its output.
- The block sits between `# BEGIN project-instructions` and `# END project-instructions` at the end of `case.yaml`. Don't edit it. Put other `execution:` keys in `prompt.md` frontmatter; the script refuses a `case.yaml` with its own `execution:` block. It also refuses `append_system_prompt` in `prompt.md`, because the harness would let that key replace the block.
- **Re-run the script** after adding a case, or after changing a fixture, `_fixtures/lib.sh`, or anything in `framework-files/rules/`. `scripts/tests/eval-project-instructions.test.sh` fails in CI while any block is stale or missing, and checks each block against an independent rendering.
- **Default: on.** Every case scaffolds an initialised project, and every initialised project loads these files, so a score without them describes a setup no user has. A description change is measured with the rules loaded too, because that is what it ships into.
- **Opt out** with the tag `description-only` in `prompt.md`, then re-run the script to drop the block. The tag can be in any YAML list form (quoted or not, inline or block). Use it only for a case that models a project where `init` never ran (plugin installed, no rules), so only skill descriptions and bodies decide. `init-render-aidir` opts out: it runs `init` on a project that has none.

Limits:
- The text goes into the system prompt, while Claude Code puts `CLAUDE.md` in the first user turn.
- Paths are repo-relative. Claude Code shows the absolute path of the run's random scratch workspace, which is not known when the text is generated.
- Files are sorted. Claude Code uses directory-listing order, which varies by filesystem.
- A block comment nested in a list item or a blockquote may be removed here; Claude Code keeps it.
- A `paths:` rule, which a real session loads once the agent reads a matching file, never loads here.
- **Release-check sees a rule change only on the cases it reuses.** The previous tag re-runs with HEAD's `evals/`, so a case that re-runs gets HEAD's rule text on both sides and the comparison cannot see the change. A case whose only change is its regenerated block is no longer re-run: its stored result, from the previous tag with that tag's rule text, is compared with HEAD's (RELEASING.md, "Eval comparison"). That pairs the two releases as shipped, but the rule change and the plugin change then count together. To measure a rule change on its own, run the affected cases on the old and the new rule text within one release (regenerate the blocks on each), or add a pair of cases, one with the rule and one tagged `description-only`.
- **Cost:** the block adds about 10 KB (~2.5k tokens) per run. Sonnet's mean cost per run went from $0.129 (v2.8.0 baseline) to $0.145, about 13% more.

A canary codeword in `CLAUDE.md` and in the last-sorted rule was quoted back in 3 of 3 Sonnet runs, and absent in 3 of 3 under `description-only`; a codeword in a `paths:` rule stayed absent (2026-09-29).

Mechanisms that don't work on 2.1.284, so nobody retries them: copying the files into the run's user config dir (CLAUDE.md loading is disabled outright); a `SessionStart` hook in that dir's `settings.json` (the harness writes that file itself, exclusively, when Bash is granted, and the run fails with `EEXIST`); `managed-settings.json` there (not read); a helper plugin with the hook listed in `plugins:` (a plugin inside `evals/` must sit inside the case directory, and one outside `evals/` is missing from the older release worktree `release-check.sh` builds).

## Adding a case

1. Create `evals/<case>/` with `case.yaml`, `prompt.md`, `fixture.sh`, `graders/`, and `grader-samples.json` with samples for every deterministic grader except Skill `tool_used` graders ([Proving a grader can fail](#proving-a-grader-can-fail)).
2. Phrase the prompt the way a user types it. Never name the skill. The one exception is a case that grades what a skill does once it runs, not whether it fires: it may start with the skill's command (`/myspec:<name> …`) and carries no right-skill grader, and a `trigger` case covers its routing. `brainstorm-visual-result` does this: when a prompt points at files, Sonnet reads them and answers itself, so brainstorm fired 1 run in 5 and the case measured routing instead of the Visual Buddy offer (#410). `trigger-brainstorm` grades routing on a prompt with nothing to read.
3. Give it **at least one deterministic grader** (`tool_used`, `regex`, `file_exists`, `tool_order`). An `llm` grader may add to it but never replace it: a judge's verdict varies between runs, and the default Haiku judge voted FAIL three times on a review that plainly passed.
4. Tag it: `skill:<name>` for every skill its graders name, the family (`trigger`, `near-miss`, `planted-flaw`, `artifact-contract`), and `capability`, with `runs: 1` beside the tags. Add `description-only` only for the opt-out in [Project instructions](#project-instructions).
5. Run `evals/_fixtures/project-instructions.sh <case>` to append the generated project instructions to its `case.yaml`.
6. Prove each grader can fail (next section), then run it a few times before promoting it to `regression`.

```yaml
# evals/<case>/case.yaml — hand-written part; the script appends the generated block
schema_version: "1.1"
name: <case>
context:
  scaffold_script: fixture.sh

# BEGIN project-instructions: generated by evals/_fixtures/project-instructions.sh, do not edit
execution:
  append_system_prompt: |
    Codebase and user instructions are shown below. …
# END project-instructions
```

```markdown
<!-- evals/<case>/prompt.md -->
---
description: "One sentence: what must happen, and what must not."
tags: [skill:<right-skill>, skill:<sibling>, trigger, capability]
runs: 1
max_turns: 8
timeout_seconds: 300
allowed_tools: [Read, Glob, Grep, Skill]
---

<the prompt, as a user would type it>
```

```bash
# evals/<case>/fixture.sh — runs as you, outside the sandbox, in the empty workspace
#!/usr/bin/env bash
set -euo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/../_fixtures/lib.sh"
myspec_init                          # .myspec.json, CLAUDE.md binding, ${aiDir} tree, .claude/rules/
add_feature feature-invoice-export-flawed invoice-export draft   # or copy_tree project-billing
git_commit_all "chore: fixture"
```

```markdown
<!-- evals/<case>/graders/right-skill.md -->
---
type: tool_used
tool: Skill
input_match: '"skill"\s*:\s*"(?:myspec:)?<right-skill>"'
---

<!-- evals/<case>/graders/not-<sibling>.md -->
---
type: tool_used
tool: Skill
input_match: '"skill"\s*:\s*"(?:myspec:)?<sibling>"'
min: 0
max: 0
arm: both
---
```

For `doctor` and `init` write `"myspec:<name>"` without the optional group: Claude Code ships built-in skills with those names, and the bare call is not ours. `code-review` is the built-in alone since 3.0 (`feature-implement` hands off to it): a sibling grader guarding against it matches the bare `"code-review"`, and since it names nothing the repo ships, the case carries no `skill:code-review` tag.

`evals/_fixtures/lib.sh` provides `myspec_init [name] [description] [stack]`, `add_feature <fixture-dir> <feature> <status> [phase] [priority]`, `register_feature <feature> <status>`, `copy_tree <fixture-dir>` and `git_commit_all <message>`. `project-instructions.sh` beside it generates each case's project instructions from the finished workspace. Shared fixture trees live beside it (`project-billing/`: a Python billing app with three features, a stale manifest and an orphan folder; `project-due-dates/`: a Python app with an approved invoice-due-dates spec and tech-spec; `spike-plate-compare/`: a spike with two rendered comparison PNGs and its notes, for the brainstorm-visual cases). A fixture used by one case lives in that case's directory (`tech-spec-review-planted-flaws/workspace/`).

## Proving a grader can fail

A grader that cannot fail is worthless, and a case that passes whether or not the plugin did its job measures nothing.

- **Regex graders:** add a `pass` and a `fail` sample to `grader-samples.json`. The fail sample is the plausible wrong answer: the review that maps REQ-004 to a step, the verdict "Approve", the spec with no User Stories heading. `node scripts/evals/check-graders.mjs` (run by `scripts/tests/eval-graders.test.sh`) fails when a grader rejects its pass sample, accepts its fail sample, or has no samples. It also checks every Skill grader against synthetic calls.
- **Other graders:** a `tool_used` grader for a tool other than Skill, a `tool_order` grader and a `file_exists` grader need a `pass` and a `fail` sample too, and the same script fails without them. A `tool_used` or `tool_order` sample is one run's tool calls in order (`[{tool, input}, ...]`); a `file_exists` sample is the list of files a run left behind. A `file_exists` grader cannot see content, so pair it with a regex on the file when an empty file would be a wrong answer (`trigger-feature-spec-scenarios`: `scenarios-have-steps`).
- **`llm` graders:** a `pass` and a `fail` sample too, each the text the judge reads: the final reply, or for a `focus: trace` grader the relevant calls of the session followed by the reply. Take the pass sample from a real run the judge passed, and make the fail sample a near miss: the same reply with only what the rubric asks for taken out. Without options the script checks only that the samples are there. `node scripts/evals/check-graders.mjs --llm` also judges each sample, one call per sample (about $0.01 each on Sonnet; `MYSPEC_EVAL_JUDGE_MODEL` picks the model), and fails when a verdict disagrees with its sample. It uses `holistic.mjs`'s judge prompt, not the harness's, so a pass there is evidence, not proof. Run it after you write or change an `llm` grader (#722).
- **Against the baseline:** `MYSPEC_EVAL_ABLATION=with-without scripts/evals/run.sh --mode full --runs 1 --models sonnet --case <case>` runs a no-plugin arm next to the plugin arm. Right-skill graders must fail there; planted-flaw and contract graders should fail more often there than with the plugin. If a case scores the same in both arms, the plugin is not what makes it pass.
- **Stability:** run it with `--runs 3` or more before tagging it `regression`. A case that flips between runs is worse than no case.

## Known gotchas

- **Hooks load.** Since 3.0 `plugin.json` declares `hooks.json`, and the eval sandbox runs myspec's hooks (in 2.x it did not). In the `feature-implement` traces (2026-10-08), `require-isolation-decision.sh` blocks the implementer subagent's first source write, because no session ever records a develop-or-worktree decision: the decision is keyed by the harness's session id, so a fixture cannot pre-record it, and `AskUserQuestion` is not granted. The implementer then stops and reports BLOCKED, as the hook tells a subagent to. The dispatch graders have already scored by then, so this costs turns, not grades. Since #825, feature-implement Step 0 records the answer itself when the prompt says where to work ("here on the current branch"), with `set-isolation.sh --this-session` (granted in `grants.txt`), so the implementer's write goes through. Hook behaviour itself is still tested in `hooks/tests/`.
- **Setup friction in `feature-implement` was the skill's, not the grant's.** About half of the stored `feature-implement` runs hit a denied Bash call, and a denied setup step (Step 2) stopped some runs before the graded dispatch. Granting the helper scripts alone (`Bash(*/lib/myspec-config.sh *)` and the like, which do match) did not help (2026-10-08, Haiku, 6 cases × 5 runs: still 26 of 30 runs with a denial, same mean score). Two reasons. The models chained those calls into compound commands with `ls`, `grep` or `echo`, where one ungranted part denies the whole command. And the skill's own state-directory step wrote under `.claude/`, which Claude Code refuses in this permission mode whatever the grant (`mkdir -p tmpdir/a` passes with `Bash(mkdir -p *)`, while `mkdir -p .claude/state/…` does not). A granted script may write there. So the skill now runs that step, the phase timing stamps and the probe artifact directory as single `lib/implement-state.sh` commands. That cut helper denials from 7 to 1 and raised Haiku's mean from 0.45 to 0.62 on the same 6 × 5 runs (2026-10-09). Never grant unrestricted Bash to get around a denial: a controller could then write source through a heredoc, which the Write-based dispatch graders cannot see.
- **Project instructions don't load on their own.** The harness disables `CLAUDE.md` loading and project settings, so a scaffolded `CLAUDE.md` and `.claude/rules/` are invisible (canary, 2026-09-29). Each case gets them through a generated `append_system_prompt` instead; see [Project instructions](#project-instructions). Path-scoped rules are still never loaded.
- **Two-arm mode hides the skill signal.** Under `--ablation with-without`, `tool_used: Skill` graders become unscored "plugin-fired indicators", so a case can score 1.0 while its skill never fired. `run.sh` defaults to `--ablation none`, where they count, and its `FIRED` column reads them either way. Sibling graders carry `arm: both` so they are scored in both modes.
- **Haiku as judge gives false negatives.** The judge is pinned to Sonnet. Prefer a regex for long outputs.
- **Turns.** A run that hits `max_turns` is recorded with an error but still graded on what it produced. Trigger cases set a low cap on purpose: the Skill call happens in the first turns, and the rest of the skill's work costs money without informing the grade. The routing cases graded only on Skill calls (`trigger-backbone-sync`, `-doctor`, `-feature-mockup-review`, `-feature-status-audit`, `-feature-update`, `-feature-verify`, `-idea-intake`, `-implement-review`, `-memorify`, `-memorize`, `-memory-lookup`, `-memory-optimize`, `-session-complete`, `route-spec-review`, `nearmiss-skill-verify`) cap at 2. The figures below are for the first ten; `trigger-backbone-sync`, `-feature-mockup-review`, `-feature-update`, `-idea-intake` and `-memory-optimize` were added with the 250-character description cap and have no stored runs yet. In the stored traces Sonnet's Skill call, and any sibling's, came on the first turn in every run, and Haiku's in all but one, where it loaded bootstrap first. At 2 turns, Sonnet scored 1.00 on 30 of 30 runs with no sibling fired, and its cost for those cases fell from $4.15 to $3.01 against v3.1.0 (2026-10-08). Haiku's scores matched or beat v3.1.0 on every case, at $0.16 against $1.46. Cases that also grade a written file (`trigger-new-feature`, `trigger-feature-spec-scenarios`) keep their longer caps, and so does `nearmiss-personal-preference`, which was not measured at 2.
- **No user.** Runs are non-interactive and `AskUserQuestion` is not granted, so skills that stop for confirmation either stop or carry on. Prompts that need a finished artifact say "don't ask me anything".
- **`--case` takes one glob.** Braces and repeated `--case` flags don't work (the last one wins). That is why `run.sh` invokes claude once per case whenever it selects cases itself (`--mode changed`, or `--case`).
- **No `---` inside grader frontmatter values.** A `pattern:` containing `---` breaks the frontmatter parser ("Unexpected EOF"); write `-{3}`.
- **Errored runs look like regressions.** A run that ends in an error (offline, proxy down, usage limit, timeout) is still graded, on an empty or truncated transcript, and the suite is not marked partial. Every `max: 0` sibling grader passes there by default. `summary.mjs` therefore drops such runs from SCORE, FIRED and WRONG, shows them in an ERRORS column, and exits 2. The one exception is hitting `max_turns`: trigger cases cap turns on purpose.
- **`auth status` passes offline.** It reads local state only, so `run.sh` also probes the API URL before launching anything; offline, it fails in seconds instead of minutes of retries.
- **Workspace `.claude/skills/` would load.** Keep fixture SKILL.md files outside `.claude/skills/` (`nearmiss-skill-verify` uses `tools/agent-skills/`), or they become project skills in the run.
