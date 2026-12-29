---
id: P018
type: procedural
hook: "guard hook blocks a CLI subcommand, bypass, global flags before the verb, alias, wrapper, gh pr checkout"
polarity: positive
feature: ""
created: 2026-12-29
validated: 2026-12-29
validation_count: 1
triggers: ["block a command in a hook", "guard bypass", "gh pr checkout", "command spelled another way"]
not_for: ["a check on file content", "a command that has only one spelling"]
anchors: [{file: "hooks/guard-worktree-context.sh", pattern: "^      gh\\)$"}]
related: ["S004"]
---

# Block a CLI command in the guard's walker, not by text match

## Procedure (Do This)
1. Add the command as a case in the guard's `walk`, where wrappers, paths and `bash -c` are already resolved.
2. Reduce it to one spelling there: drop global flags in any position, stop at a comment, map aliases.
3. Test a block for each spelling: flag before the verb, flag after it, full path, alias, `bash -c`, inherited `GIT_DIR`.
4. **Verify**: harmless uses still pass, such as another worktree, `--worktree`, or the command quoted in a comment body.

## Why This Works
A text match sees one spelling, but the shell accepts many. The walker has already split the command into words.

## What Fails (Reference Only)
- The first `gh pr checkout` block in #942 → 5 bypasses, all found in review

## Verification
- [ ] `TZ=UTC bash hooks/tests/guard-worktree-context.test.sh` has a block case for each spelling and an allow case for each harmless use
