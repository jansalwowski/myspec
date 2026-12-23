# Write access refused (update Step 1.4)

Claude Code treats every path under `.claude/` as sensitive. It asks before each write there, whether the write comes from the Write or Edit tool or from a Bash redirect or `cp`. `--permission-mode acceptEdits` does not lift this, and neither does an `--allowedTools` rule such as `Edit(.claude/rules/**)`. A headless run (`claude -p`) has nobody to answer, so the write is refused. Without this check, an update wrote the `${aiDir}` files and then stopped at the first rule (#854).

When the probe write was refused:

1. Write nothing else. Leave `.myspec.json` as it is, `frameworkVersion` included.
2. Never write the rules another way, such as a script that writes the file itself or a command the check does not parse. That is a way around the user's permission settings, and the next run could not count on it.
3. Stop with:

   "myspec update needs to write `.claude/rules/`, and Claude Code refused it in this session. Nothing was changed. Run `/myspec:update` in an interactive session and approve the writes under `.claude/`, or run it headless with `--permission-mode auto` or `--permission-mode bypassPermissions`. An `--allowedTools` rule does not lift this check."

When the probe file was written but its `rm` was refused, stop the same way, and also ask the user to delete `.claude/rules/myspec-write-probe.md`: it is the only file this run left.

A refusal from a hook is not this case: its block message says what to do. Do that, then try the probe again.
