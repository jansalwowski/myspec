# Milestone Probe Gate

Read from SKILL.md Step 5 (b), before dispatching the probe executor. It applies only when the milestone carries a `**Checkpoint probes:**` block. `<plugin lib>` is the path SKILL.md resolves.

## Dispatch

Dispatch the plugin agent `myspec:probe-executor` (Agent tool, `subagent_type: "myspec:probe-executor"`, `mid` tier) — never general-purpose, which keeps the edit tools the executor's definition removes. One executor per milestone, `mixed` included, so probes run in plan order.

Its prompt is the payload and nothing else:

- the `**Checkpoint probes:**` block, verbatim and whole (after a fix phase: see below)
- the checkout's absolute path, with `BASE_SHA`
- the artifact directory (`ART`, below)
- the Target override: an address the user gave for a `NEED:` line, else "none"
- the scratch-env script: `"<plugin lib>/myspec-config.sh" get probes.scratchEnvScript`, unquoted, or "none" when it prints `null`, so every probe run reuses the project's provisioning instead of rebuilding the scratch database, cache and buckets by hand

Never the spec rationale, the plan's reasoning, implementer reports, phase verdicts, or your view of the milestone.

Create the artifact directory before each dispatch, in the main checkout's gitignored `.myspec/probes/` rather than `mktemp`, so the artifact paths in the Execution Log still open after a restart; each dispatch gets the next free `run-R`:

```bash
"<plugin lib>/implement-state.sh" probe-run {feature} N
```

It prints the new `.myspec/probes/{feature}/milestone-N/run-R/` path (`ART`). Never put artifacts under `.claude/`: Claude Code refuses a write there, by Write or by a Bash `mkdir`, `cp` or redirect, as a sensitive path, and a headless run has no one to approve it.

The executor loads no project CLAUDE.md, so what the target needs to start must be on the Target and Scratch env lines; a gap comes back as a `NEED:` line.

## After a fix phase

A phase added by [fix-blockers.md](fix-blockers.md) brings its milestone back to this gate. Dispatch the block's setup lines (Target, Ports, Scratch env, Scratch setup) and only the probes with neither a passing `Probe` line nor a `Waiver` line in the Execution Log. Leave out a probe that another one names in `(replaces …)`. When none is left, dispatch nothing: the gate has already passed.

## Paid probes

Before dispatch, check each probe line for a paid check ([paid-checks.md](paid-checks.md)). When a probe is one, ask the user before dispatching, naming the command and that each case is a full model session. Offer: **run** it in the narrowest form (one case, one run, no baseline arm, a cost ceiling), which replaces that probe line in the block you dispatch; or **waive** it, logged as a `Waiver` below, and leave that line out of the block. Apart from the fix-phase rule above, these two user-approved edits are the only changes to the verbatim block: the executor runs every line it receives as written. Asking is not dropping a probe: the user decides, as for any waiver.

## Reading the report

You never run, reword, or drop a probe yourself: the agent that did the work must not be the one that decides whether its verification ran, and tests green is not a substitute. Copy each probe line into the Execution Log as `Probe (Milestone N): …`.

The gate passes only on `PROBES_PASSED`, with an observed value and artifact on every line. A missing report counts as BLOCKED, and FAIL or BLOCKED is a hard stop — ask the user, putting each of the report's `NEED:` lines to them first:

- **fix** → run the finding through the Step 4d fix loop (or, for a `NEED:` line, get what it names from the user), then re-dispatch the executor with the same probes, the next `run-R` directory, and any Target override the user gave
- **waive <P|D><n>** → log `Waiver (Milestone N): …`; the probe stays unrun, and the completion report says so
- **stop** → as in Step 5 (c)

## Demo teardown

The executor stops everything it started, except what a SERVED demo needs. That stays up so the user can click through it, and its `demo.pids` lines are in the report and in `$ART/demo.pids`. Stop it at the first of these points, unless the user asked to keep it:

- the user answers at Step 5 (c), or at completion.md step 4 for the final milestone
- the user answers **fix** or **stop** at the hard stop above: stop it before the re-dispatch
- a resumed session starts (resume.md step 2)
- before each dispatch of this gate, so the executor finds no demo from an earlier run serving its Target, one from an older version included

To stop it, take every file that `"<plugin lib>/implement-state.sh" demo-pids {feature}` prints:

1. For a line that ends in `<pid> <command>`, run `ps -o command= -p <pid>`. Kill the PID only when it prints the same command: a PID from an earlier boot can belong to another program now.
2. For a line that ends in `stop <command>`, run that command.
3. Check that each URL no longer answers. When one still answers, show the user what listens on its port and ask; never kill by port.
4. Rename the file to `demo.pids.stopped`, so no later session acts on it again. A file under `.claude/` (left by an older version) may refuse the rename in a headless run: leave it, because step 1 keeps a later run from killing another program.
