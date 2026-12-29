# Check or Memory

Read by `session-complete` (Step 3) and `memory-create` (Step 2). A memory helps only when an agent finds it and follows it. A check runs every time.

## Decide

Ask of each lesson: could a script catch this mistake, in a file, in a diff or in a command's output, without judgment?

| The lesson | Result |
|---|---|
| A mistake with a fixed shape: a banned call or import, a missing or misplaced file, a wrong name, a forbidden config value, a command that must run first | Propose a check |
| It needs judgment (when to ask someone, which design fits), or it is a fact or a decision with nothing to violate | A memory, as before. Say nothing about checks |
| A memory already covers the mistake and it was made again in this session | Say that the memory did not prevent it, and propose a check. When no script can catch it, propose better `hook` and `triggers` for that memory instead, so that it is found next time |

## Find the place

Read what the project already runs before you name a place: `.claude/verification.json`, the linter's config, the tests, git and Claude Code hooks, the CI workflow. A check that exists but does not run, or that misses this case, is the proposal: repair it instead of adding a second one. Otherwise take the first that can express the rule: a rule of a linter that the project uses, a test, a hook, a CI job.

## Propose, never write

The user decides. A check is a source change of its own, so do not write it in this run, not even when the user picks it. Show it like this:

```
Check: a migration without a rollback step fails the test suite
Where: `tests/migrations.test`, one new case over every file in `migrations/`
Catches: `0042_add_due_date`, which has only an `up` step
Allows: a migration with both steps, or one marked as irreversible
```

`Catches` is the mistake as it happened. `Allows` is the correct code that looks closest to it. When the user picks the check, print this block again as the task for a fresh session or for this one after the wrap-up, and say that nothing enforces the rule until it is built.
