# Plan Freshness

Read from SKILL.md Step 1 when the plan's front-matter has `planned_against: <sha>`. `<plugin lib>` is the path SKILL.md resolves.

Collect the `Modify:` paths of every task not yet `[x]`. `$INTEGRATION` is the branch feature work merges into: the one CLAUDE.md or the topology file names, else the default branch. Run `"<plugin lib>/plan-freshness.sh" check <sha> "$INTEGRATION" <paths>` and act on its exit status:

- **0, `fresh`** — proceed.
- **1, `stale`** plus the changed paths — warn with the list, log a `Ruling:` naming the files (cost if wrong: a stale task snippet costs a fix round), and tell each task that modifies a listed file that it changed after the plan was written.
- **2, `unknown: <reason>`** — warn "cannot verify plan freshness — <reason>" and proceed. Never read it as fresh.
