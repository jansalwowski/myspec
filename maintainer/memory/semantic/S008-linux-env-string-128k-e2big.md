---
id: S008
type: semantic
hook: "E2BIG, Argument list too long on Linux CI only, large env var, long file list"
topic: shell
feature: ""
created: 2026-12-21
verified: 2026-12-21
anchors: [{file: "lib/stop-gate/run.sh", pattern: "^SESSION_FILES_ENV_MAX="}]
source_session: "2026-12-21-hook-script-speed-v3-16-1-release"
related: ["S006"]
---

# Linux caps one environment string or argument at 128 KiB

Linux refuses to start a process when any single environment string or argument is longer than 128 KiB (MAX_ARG_STRLEN), and the call fails with E2BIG ("Argument list too long"). macOS has no limit for each string, so the same code passes there.

**Source**: #756. A stop-gate test with 4000 paths in `MYSPEC_SESSION_FILES` passed on macOS and failed on Linux CI (2026-12-20).
**Implication**: Pass a list that can grow without bound in a file. `lib/stop-gate/run.sh` always sets `MYSPEC_SESSION_FILES_FILE`, and sets `MYSPEC_SESSION_FILES` only when the list is under `SESSION_FILES_ENV_MAX` (100000 bytes).
