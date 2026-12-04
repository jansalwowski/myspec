# Cross-file context checks

Surface B runs these three checks; put this file's sections in the B brief. Each one needs more than one file, so a single-file skill-verify run cannot see it. Report every finding as a recommendation: a project may have a reason (Constraints, "Severity follows false-positive rate"). The severity orders them in the report.

## Dispatch contracts outside SKILL.md

**Severity:** High

**Scope:** every subagent prompt in a file no skill-verify run reads: Workflow scripts (`workflows/*.js`, and any script a skill starts through the Workflow tool), prompt templates shared by several skills, and agent definitions (`.claude/agents/*.md`, plus `agents/*.md` when the project is itself a plugin with a `.claude-plugin/plugin.json`). Find the Workflow calls with `grep -nE '\bagent\(' <script>` and read each prompt they pass. An agent definition is the subagent's whole prompt: its report section is the contract every skill that dispatches it relies on.

**Satisfied by:** the prompt states a return size cap and a return format. In a Workflow script, the `agent()` call's `schema:` option is the format, and the cap may sit in the prompt or in the schema (a field described as "the last 40 lines", a `maxItems`). A structural cap counts as skill-verify defines it: one line per probe, per ID or per finding, a fixed set of sections, no preamble. A free-prose section has no bound.

**Flag when:** either part is missing. The rule and its reason are skill-verify's [Subagent dispatch contract](../../skill-verify/references/context-engineering.md#subagent-dispatch-contract).

```text
✗ await agent('Review the diff and tell me what you think.', { label: 'review' })
✓ await agent('Review the diff against the plan. Return at most 10 findings, worst first.', { label: 'review', schema: FINDINGS })

✗ agents/<name>.md: "## Report: summarize what you found and anything the controller should know."
✓ agents/<name>.md: "## Report: one line per probe as `<label>: PASS | FAIL | BLOCKED — observed: <excerpt>`, one NEED: line per blocker, then a verdict line."
```

## No-skill baseline evidence

**Severity:** Low

**Satisfied by:** an eval run with the no-skill arm for a case that targets the skill: a `claude plugin eval` result whose `aggregate-result.json` has `suite.ablation` set to `"with-without"`, or a committed note of the difference between the two arms.

**Flag when:** a project skill has no eval case, or its cases ran only with `ablation: none`. A case can pass because the model already does the task; the skill then costs tokens on every load and adds nothing, and only the baseline arm shows it. Eval results are often gitignored, so look in the main checkout too, and report "no evidence found", not "never run".

**Recommend:** `claude plugin eval` with `--ablation with-without` on the skill's cases. In the myspec repo itself: `MYSPEC_EVAL_ABLATION=with-without scripts/evals/run.sh --mode full --runs 1 --case <case>`.

```text
✗ release-notes: no evals.
✓ release-notes: 2 eval cases, every stored result has ablation "none"; run one with-without to show the skill beats no skill.
```

## Compaction state in long-running skills

**Severity:** Medium

**Scope:** skills with several phases, a resume path, or work that outlasts one context window. feature-implement is the model case: its run state goes through `lib/session-event.sh` and the plan's Execution Log.

**Satisfied by:** the skill names the state that must survive a compaction (current phase, base commit, task statuses, open findings), names where it is written (a file, a state-file key, a section of a document), and reads it back on resume.

**Flag when:** such a skill keeps that state only in the conversation. After `/compact` the skill body is attached again but the conversation is summarised, so the agent repeats a phase or skips one. skill-verify's Progress tracking row asks for a checklist; this check asks whether the state outlives the context.

```text
✗ Keep track of which tasks are done and continue from there after a break.
✓ After each task, append "Task N: done <sha>" to the plan's Execution Log. On resume, read that log first: the conversation may have been compacted.
```
