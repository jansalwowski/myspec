---
id: P014
type: procedural
hook: "bash test helper ok, $? after command substitution in description, check always passes, mutation check"
polarity: negative
feature: ""
created: 2026-12-19
validated: 2026-12-19
validation_count: 1
triggers: ["ok \"", "$?", "always passes", "mutation check not caught", "got: $(cat"]
not_for: ["tests whose description holds only plain variables", "test frameworks that capture the status themselves (bats run)"]
anchors: [{file: "lib/tests/worktree-before-remove.test.sh", pattern: "^GOT=\\$\\(cat \"\\$LOG\"\\); \\["}]
related: ["P012", S006]
---

# Read a value into a variable before an `ok … $?` check

## Procedure (Do This)
1. Read what the check compares into a variable first: `GOT=$(cat "$LOG"); [ "$GOT" = x ]; ok "desc (got: $GOT)" $?`.
2. Never put `$(…)` in the arguments of `ok "…" $?`.
3. **Verify**: turn the fix off and run the suite. The check must fail.

## Why This Works
The arguments of `ok` are expanded before `ok` runs. A `$(…)` in the description runs a command, so `$?` holds that command's status (0 for `cat`), not the result of the test before it.

## What Fails (Reference Only)
- `[ "$(cat log)" = x ]; ok "desc (got: $(cat log))" $?` → passes whatever the log holds. In #726, 4 such checks passed with the feature broken, and only a mutation check showed it.

## Verification
- [ ] `grep -nE 'ok "[^"]*\$\(' <test file>` prints no check that ends in `$?`
- [ ] Each new check fails with the fix turned off
