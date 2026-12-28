# Changing Scope Mid-Plan

Read from SKILL.md Step 1, when `${aiDir}/features/{feature}/implementation-plan.md` exists. The plan is still active, so spec, tech-spec and plan change together, with one approval. Finished work and the Execution Log stay. SKILL.md's Steps 2 and 3 apply; this file replaces the status rule of Steps 3 and 4, the Implementation Steps rule of Step 4, and Steps 5 and 6. `<plugin lib>` is the path SKILL.md Step 1 resolves.

## 1. Read the plan's state

1. No implementer of this plan may still be running: wait for its report first.
2. Read the whole plan, Execution Log included. `"<plugin lib>/plan-checkbox.sh" <plan> 1 2 3 …` prints each task's state.
3. A task is **finished** when it is `[x]`, or when it is `[~]` and a restart keeps its work. That is one of: a commit with the line `Plan-Task: <N>` since its phase's `Base (Phase N)`; a stamp after `implement` in `phase-N.times`, in the directory that `"<plugin lib>/implement-state.sh" init {feature}` prints; or a `Base (Phase N)` entry for a phase whose worktree `{feature}-p<N>` is still in `git worktree list`. Every other task is **open**.
4. A milestone is **finished** when every task is `[x]` and every checkpoint probe has a passing `Probe` line or a `Waiver`.

## 2. Check the intent

The intent changed when spec.md's Overview and Goals no longer describe what the user wants, not when a requirement under them did. Then stop before drafting, say what changed, and ask: "This is a different goal than {goal}. Make it a new feature?", options "New feature: /myspec:feature-spec (Recommended)" and "Change this feature anyway". For a new feature, leave these documents and the plan as they are, and give the plan back as section 6 says for "Cancel".

## 3. Draft

**spec.md and tech-spec.md:** SKILL.md Steps 3 and 4, with two differences.

- `status` does not go to `draft`: the approval in section 4 covers the change. When a document already is `draft`, say so in the summary, with what it holds that the plan does not know yet. "Apply" then approves that too and sets `approved`.
- Edit the Implementation Steps outline in place and keep its other steps: this version has not shipped yet.

**The plan:** put every task in exactly one row. Compare the change with what the task built or will build: its Spec contract, Files, Interfaces and tests.

| Task | When | What happens |
|------|------|--------------|
| Kept | The change does not touch it | Nothing. Not a word of it changes |
| Needs work again | Finished, and the change alters or drops what it built | It keeps its text and checkbox. A new rework task changes the code, and the old task gets one line under its heading: `**Reworked by:** Task {M}: {what changes}` |
| Changed | Open, and the change alters it | Rewrite its text in place. Leave its checkbox: a restart re-executes a `[~]` task from the new text |
| Removed | Open, and no longer needed | Delete its section and its Execution Order entry |
| Added | Work no task covers | A new task |

- A finished task is never set back to `[ ]`. Its commit and its phase's logged base would make a restart take the old code for the new work.
- Rework and added tasks take the next free task number and go in new phases with the next free phase number, in the first milestone that is not finished. When all are finished, add a milestone. A number is never used twice.
- The phase of a rework task depends on the phase of the task it reworks. A later open phase that uses the rework depends on the rework's phase.
- When the reworked task's own phase is not complete, move its open tasks that use the rework to a new phase after the rework. The old phase then closes with its finished tasks, and no cycle appears.
- A changed or removed `[~]` task may have a worktree `{feature}-t<N>`. On "Apply", discard it with `"<plugin lib>/task-worktree.sh" discard {feature}-t<N>`: its code follows the old text.
- Checkpoint probes: correct a wrong probe in place when its milestone is not finished. A finished milestone keeps its probe, and the corrected one, with a new ID, goes in the milestone that holds the rework.

## 4. One summary, one question

Show no full documents and write no file yet. Show:

- SKILL.md Step 5's lines for spec.md, tech-spec.md and `CHANGELOG.md`
- One table with every task: number and name, row name from section 3, and the reason in a few words. Put the tasks that need work again first
- `/myspec:cross-spec-validation` as a possible later check, only when another spec uses what changed

Then ask with `AskUserQuestion`: "Apply this scope change to the spec, the tech-spec and the plan?", header "Scope change":

| Option | Does |
|--------|------|
| Apply and continue implementing (Recommended) | Sections 5 and 6 |
| Apply and stop | Section 5, then name `/myspec:feature-implement` as the next step |
| Revise | Ask what to adjust, draft again, show the summary again |
| Cancel | Write nothing, then section 6 |

**The plan was never approved** when `feature-plan` called this skill, or when its `## Implied Failures` has an `ASK` row. Then leave out "Apply and continue implementing" and recommend "Apply and stop": section 5 resolves the `ASK` rows that the change answers, and the next step is `/myspec:feature-plan`, from Step 4.5 to its approval question, not `/myspec:feature-implement`.

Autopilot answers neither this question nor the one in section 2: a scope change is the user's decision. Naming the change, or asking to continue with it, is the request and not the approval: the user has not seen yet what it does to finished tasks. Only explicit words about this change count as "Apply" in advance, such as "I approve this change to the spec and the plan" or "apply it without asking me". "Proceed without asking" only turns on autopilot. When you cannot ask, end the reply with the summary, this question and its options, write nothing and stop.

## 5. Write

1. spec.md, tech-spec.md and the `CHANGELOG.md` row.
2. The plan. Write rework, changed and added tasks by [plan-templates.md](../feature-plan/references/plan-templates.md): verbatim Spec contract from the new text, Files, Touch only, Interfaces, a test that fails on the current code, checkboxes `[ ]`. A rework task modifies the code that exists, so read that code first. Every caller and test of what it changes belongs to a task.
3. The rest of the plan: Execution Order, Global Constraints, the checkpoint probes from section 3, one Spec Coverage row for each changed or added `REQ-`, `AC-` and step (a dropped one loses its row), the `## Implied Failures` rows that the change settles, `based_on_spec_version`, `last_updated`.
4. The Execution Log: change no existing line, and append `Scope change (spec v{N}): {what changed} — rework: Task {a} → Task {b}; changed: …; added: …; removed: …`, with "none" for an empty list.
5. Run the checks in [plan-self-check.md](../feature-plan/references/plan-self-check.md) on the rework, changed and added tasks and on every changed probe, and `node "<plugin lib>/spec-coverage.mjs" ${aiDir}/features/{feature}`: fix its findings until it exits 0, and compare yourself what it cannot (exit 2, or a `note:` line). When one changes what the summary said, tell the user and ask again.
6. Commit only these files on the current branch, and say so in one line: `docs({feature}): change scope to spec v{N}`. On a detached HEAD, the default branch or a protected branch, or in the main checkout of a develop-mode session, leave them uncommitted and say so. In the feature's worktree, commit in develop mode too.

## 6. Continue

For a plan that was never approved (section 4), go back to `/myspec:feature-plan` Step 4.5 instead of this section. Otherwise invoke `/myspec:feature-implement`. It starts as after a restart: it skips finished tasks and recovers its state from the Execution Log.

On "Cancel", or when the change becomes a new feature: invoke it too when a running `feature-implement` called this skill, because that run is stopped. Otherwise name it as the way to continue the plan.

## Verification Checklist

- [ ] No file changed before the user approved the summary, or the change in advance (section 4)
- [ ] Every task that was `[x]` is still `[x]`; `git diff` shows no change in a kept task's section
- [ ] Every finished task that the change touches has a `**Reworked by:**` line that names an existing task
- [ ] No old Execution Log line changed, and a `Scope change` line was added
- [ ] `spec_version`, tech-spec.md's and the plan's `based_on_spec_version` are equal, and both documents are `status: approved`
- [ ] Spec Coverage holds a row for every requirement, acceptance criterion and step in the new documents
