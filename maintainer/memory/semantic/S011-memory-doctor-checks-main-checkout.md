---
id: S011
type: semantic
hook: "memory-doctor in a worktree, clean result for the wrong checkout, --root"
topic: memory-doctor
feature: ""
created: 2026-12-29
verified: 2026-12-29
anchors: [{file: "lib/memory-doctor.mjs", pattern: "^function defaultRoot\\(\\)"}]
source_session: "2026-12-29-doctor-audit-fixes-and-v3-20-0-release"
related: ["P001"]
---

# The memory doctor checks the main checkout by default

`lib/memory-doctor.mjs` examines the main checkout, even when it runs in a linked worktree, because duplicate detection has to see every worktree and ref.

**Source**: The memory work for #944, done in a worktree (2026-12-29). The `--root` note in the script's header.
**Implication**: Pass `--root=.` to check memory edits made in a worktree. Without it, a clean result says nothing about them.
