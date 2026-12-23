# Implied Failures

Second half of Step 4.5 of `feature-plan`, on every plan, after the Spec Coverage table. That table starts from what the documents say. A failure that the spec implies and never states has no row, so no test covers it and nobody asks the user about it.

## Find them

Go through `spec.md` requirement by requirement, with the tech-spec and the code the tasks touch open, and ask what can go wrong that neither document mentions:

- Two people, or a person and a job, change the same data: one opens it, the other saves, then the first one saves an old copy over it.
- One item in a loop, or one step in a sequence, fails and the rest is still to do.
- The same action runs twice: a double click, a retry, a restarted job.
- Something is deleted or changed between the moment it was read and the moment it is used.
- Input that the requirement allows but did not picture: empty, very large, malformed, another language or time zone.

Drop a failure that the documents settle or put out of scope, that a planned test already covers with the behavior the documents require, that the project's framework already handles, or that is both rare and harmless. Rank the rest by harm first, then by how often it happens: a failure that silently loses or changes what a person made, sends something wrong, or costs money comes before one that the person sees and can repeat. Keep the first five. Five is a limit, not a target: an empty list is a valid result.

A task or test that you already wrote can hold a choice that no document makes, such as a test named "last save wins". That is not coverage: take the choice out of the task and make it an `ASK` row.

A missing piece of design, such as a step for a page that the spec requires, is not an implied failure. That is a Spec Coverage gap.

## Decide who answers

| The failure | Do |
|---|---|
| The documents answer it: a requirement holds only if the software behaves one way | Add the test, and the code that passes it, to the task that owns the code. Quote that requirement in the task's Spec contract, and add the test to the Test cell of its Spec Coverage row: the phase reviewer checks the tests named there. Never a new task |
| It is a product decision: at least two behaviors fit the spec, and its users would notice which one they got (whose change survives, whether to retry, what is refused) | Ask the user in Step 5. Choose nothing: not in a task, not as "the simplest" or "the default", even when the current design already leads to one of the behaviors |
| A test is not worth it | Give the reason in one line |

## Record

Write the section between `## Spec Coverage` and `## Plan Self-Check`:

```markdown
## Implied Failures

| Failure | Implied by | Result |
|---------|------------|--------|
| One file in the nightly import is broken | REQ-002 "imports every file in the folder" | T3: `tests/import/run.test` › a broken file does not stop the others |
| Two admins rename the same folder at the same time | REQ-005 "any admin can rename a folder" | ASK: last rename wins, or the second admin gets a warning? |
| The disk is full during an export | REQ-007 | No test: the platform alerts on disk space before it fills |
```

When nothing is left after the filter, write "None found." and nothing else.

## Ask and apply the answers

In Step 5, before the approval question, ask every `ASK` row with `AskUserQuestion`. The options are the possible behaviors, each with what its users see. Mark none as `(Recommended)`, so autopilot does not answer it. With no way to ask, list each question in the reply with its options; the row stays `ASK`, the plan is not ready for approval, and `feature-implement` refuses it.

Get all the answers first. Then, for each answer that the tech-spec's design already allows, "leave it as it is" included:

1. Add the chosen behavior to `spec.md` as an acceptance criterion with the next free ID. The final review reads it there, so it does not report the user's choice as a defect.
2. Add its test, and the code it needs, to the task that owns the code. Quote the criterion in that task's Spec contract and give it a Spec Coverage row.
3. Replace `ASK: …` with the task and the test.

When all are in, once: add 1 to `spec_version` in `spec.md`, set `based_on_spec_version` in `tech-spec.md` and the plan to the same number, and set `last_updated` in all three. Then run Step 4.5's ID check again, and Step 4.6 on every task that changed, blast radius included, and update `## Plan Self-Check` before the approval question.

An answer that needs a design the tech-spec does not have, such as a new column or endpoint: apply the other answers first, then run `/myspec:feature-update` with this one. It changes the three documents and returns here, to Step 4.5.
