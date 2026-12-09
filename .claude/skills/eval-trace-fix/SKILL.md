---
name: "eval-trace-fix"
description: "Use when a failing or low-scoring eval case in .eval-results/ should become a proposed skill edit. Repo-local maintainer skill (not shipped with the plugin). Keywords: eval failed, why did this case fail, fix skill from trace, low eval score. Do NOT use to write or change graders or fixtures, for a 15-run A/B (scripts/evals/run.sh --mode screen), or to audit a skill without a failing case (skill-verify)."
---

# Eval trace fix

Turn one failing eval run into a draft skill patch, backed by the trace. Repo-local maintainer skill: it lives in `.claude/skills/` and is not shipped in the plugin.

**Announce at start:** "Reading the trace of <case>."

## Rules

- Draft only. Show the patch and its evidence, then stop. Apply it only after the maintainer approves it.
- One run is weak evidence: Sonnet swings by about 1 in 10 on its own (P007). A patch needs a step the trace shows the agent misreading or skipping, not only a low score.
- Patch the skill only when the skill text caused the failure. When the grader, the fixture or the case prompt caused it, say so and propose nothing for the skill.
- Edit in a worktree from `origin/main`, never in the shared checkout (fix-issue step 1).

## Workflow

### 1. Find the failing run

The argument is a case name or a results directory. Results are in `.eval-results/<job>/<model>/` or `.eval-results/<job>/<model>/<case>/` (`evals/README.md`, "Running"). A screen writes `<out>/base/<round>/` and `<out>/head/<round>/`: read only `head/`, because `base/` ran the old skill text. Take the newest `aggregate-result.json` that holds the case with a failed run, and note its model (the `<model>` directory):

```bash
jq '.. | objects | select(.name? == "<case>") | .arms.with[]
  | select(.passed == false) | {tracePath, error, graders: [.graders[] | select(.passed == false) | {name, explanation, judgeVotes}]}' <aggregate-result.json>
```

Write down each failing grader, its explanation, and the votes. Read the grader file in `evals/<case>/graders/` for what it checks.

### 2. Get the trace

`tracePath` points into the run's sandbox, which is deleted unless the run kept it. An `llm` grader's `evidence` field holds only the start and end of the trace, with the middle elided (`[…N messages elided…]`), so it shows the final reply but rarely the step that failed. If the file is gone, re-run the case with traces kept. Ask before spending: a run costs what its last `costUsd` was, plus the judge.

```bash
# wrapper: adds --keep-temp after `claude plugin eval <dir>` (P007)
w="${TMPDIR:-/tmp}/claude-keep-temp"
cat > "$w" <<'SH'
#!/usr/bin/env bash
[ "$1 $2" = "plugin eval" ] && exec claude plugin eval "$3" --keep-temp "${@:4}"
exec claude "$@"
SH
chmod +x "$w"
TZ=UTC MYSPEC_EVAL_CLAUDE="$w" MYSPEC_EVAL_MAX_COST_USD=<cap> \
  scripts/evals/run.sh --mode full --runs 1 --models <model of the failing run> --case <case>
```

A passing run does not explain the failure. Re-run until one fails, within the agreed cap, and keep a passing trace for comparison. If no run passes within the cap, record that and go on without the comparison.

### 3. Read the trace

`trace.jsonl` is the session's stream-json: one event per line. A subagent's events carry its `parent_tool_use_id`. List the controller's tool calls in order:

```bash
jq -c 'select(.type == "assistant" and .parent_tool_use_id == null) | .message.content[]
  | select(.type == "tool_use") | {name, input: (.input | tostring | .[0:300])}' <trace.jsonl>
```

Find the first event where the run left the path the failing grader checks: the call it never made, the prompt that carried what it must not, the reply line that is missing. Quote it with its line number in the trace (`grep -n`). Do the same on the passing trace and note where the two runs split.

### 4. Find the skill step

The case's `skill:<name>` tags name the skills in play. Read `skills/<name>/SKILL.md` and the files it sends the agent to (sibling `.md` files, `references/`, `skills/_shared/`), and find the step the agent was following at that event. Classify the cause:

| Cause | Sign in the trace | Outcome |
|---|---|---|
| Skill text missing or ambiguous | the agent did what one reading of the step allows | draft a patch |
| Skill text ignored | the step is clear and the agent skipped it | draft a patch only if a wording change would make it harder to skip and a passing run, if there is one, shows the same step read correctly; otherwise report noise |
| Grader | the run did what the skill and case ask, and the grader still failed | propose a grader change instead; no skill patch |
| Fixture or sandbox | a denied tool, a missing file, an infra error | report it; no skill patch |

### 5. Draft the patch

Write the smallest change to the step: a unified diff against the file that holds the step, that stays within `.claude/rules/skill-optimization.md`. Do not apply it. Show the maintainer:

1. The case, the run, the failing graders with their explanation.
2. The trace event, quoted with its line number, and the passing run's matching event.
3. The skill line it came from, and the cause from step 4.
4. The diff, and what else the step governs that the change could break (other cases tagged with the skill).

Stop and wait for approval.

### 6. After approval

1. Apply the diff in a worktree on a branch `fix/eval-<case>`, and commit it: the screen selects cases from committed changes only (`git diff <base> HEAD`), and an uncommitted patch runs nothing.
2. Run `/myspec:skill-verify` on the skill. Fix what it finds in the changed lines.
3. Re-run the case on base and patched: `TZ=UTC scripts/evals/run.sh --mode screen --models <model> --case <case>`. `better` settles it. `inconclusive` needs the 15-run A/B the screen prints (P007). `worse`: drop the patch and report back. One passing run proves nothing.
4. Push and open the PR as fix-issue step 7 does, with the evidence from step 5 and the screen verdict in the body. Without an issue, leave out `Closes #N`.

## Verification Checklist

- [ ] The failing graders, their explanations and the trace path are recorded
- [ ] The trace event that caused the failure is quoted with its line number, next to a passing run's event, or "no passing run within the cap" is recorded
- [ ] The cause is classified; no skill patch for a grader, fixture or noise cause
- [ ] The diff was shown and not applied before the maintainer approved it
- [ ] After approval: skill-verify ran, and the screen verdict is in the PR
