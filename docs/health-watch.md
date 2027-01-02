# Health watch

One slow check costs every agent that runs it. The health watch measures checks while work goes on, and tells the agent that is waiting, so a slow test does not stay unnoticed until somebody reads a report.

A check is a test, lint or type-check command.

## What you see

| Where | When | What |
|---|---|---|
| A note to the agent, after its command | The check took 2 minutes or longer, and it is the second slow run in 7 days, or it took at least twice its usual time and 30 seconds more | How long it took, how many slow runs by how many agents and sessions, the total waiting time, the change against earlier runs, and a next step |
| `lib/verify-suite.sh` output | Every run | The time of each check, and a `slow` line for a check that is slow again, or that took at least twice its usual time and 10 seconds more |
| `/myspec:bootstrap` | Start of a session | `**Check health**`: the 1 to 3 checks that cost the most time in the last 7 days, each slow at least twice |

The usual time is the median of earlier passing runs, and needs 2 of them. A pipe (`make test | tail`) hides whether the check passed, so such a run is recorded with an unknown result. With fewer than 2 passing runs, the unknown ones count too, but only those that took at least half as long as the longest. So a run that failed early does not make the usual time too short. The note says which runs it used.

The note gives facts and blocks nothing. Each agent of a session gets it once per check. When another agent got the same note in the last day, the note says how many minutes ago, so that two agents do not start the same fix. There is no lock.

## How it works

`hooks/watch-slow-checks.sh` runs after each Bash call. It reads the time from `duration_ms` in the hook's input, which leaves out permission prompts. A command under 30 seconds ends there, without starting a process (one for an input over 4096 characters).

**Which commands count.** First the commands in `.claude/verification.json`, whatever their names. Then a command with a word such as `test`, `spec`, `lint`, `check` or `e2e` in its name, script or target, or a known test, lint or type-check tool. A command that waits does not count: a loop, `sleep` of 10 seconds or more, `--watch`. Builds and installs do not count, unless they are in `.claude/verification.json`.

**The ledger.** `.claude/state/slow-checks.tsv` in the main checkout, shared by all sessions and worktrees. Each row has the check, its time, exit status, session, agent and branch. The file is gitignored and stays on your machine. At 256 KB it becomes `slow-checks.old.tsv`, which replaces the one before.

**The check's name in the ledger.** The same check in two worktrees is one row. So the name leaves out `cd`, worktree paths, environment variables, redirections and filters such as `| tail`. It keeps the directory below the checkout root, as in `(apps/web) make test`. Inside a container (`docker compose exec app sh -c "cd /app && make test"`) the command in the quotes is read, and the directory is the container's.

**Secrets.** The name is stored and shown, so values that may be secrets become `***`: `NAME=value` in an option such as `--env`, an option or variable with a name like password, token or key, header values, the `-p` option's attached value, and `user:password@host`. When in doubt the value goes. Two commands that differ only there then share one row.

`lib/verify-suite.sh` and the stop gate add the exact time of each check they run for 5 seconds or longer.

## Settings

```json
{ "feedback": { "healthWatch": true, "slowCheckSeconds": 120 } }
```

- `healthWatch: false` turns everything off except the times `verify-suite.sh` prints. `MYSPEC_DISABLE_HEALTH_WATCH=1` does the same for one shell.
- `slowCheckSeconds` is the time from which a check is slow. The lowest value is 30. Raise it when your normal suite takes longer than 2 minutes.

## Limits

- A command in the background is not measured: Claude Code sends no event with its duration when it ends. A command that Claude Code moves to the background at its time limit is not recorded either.
- A check that got faster than 30 seconds leaves no new row, so the bootstrap line can name it for up to 7 days after the fix. The line says how long ago the last slow run was.
- A secret given as a plain word, with no option or name that says so, is not recognised.
- The time belongs to the whole command. In `make build && make test` the build counts too.
- A busy machine makes checks slower. That is why one slow run alone gives no note.
