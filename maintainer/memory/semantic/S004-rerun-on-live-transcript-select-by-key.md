---
id: S004
type: semantic
hook: "skill reruns script on own live transcript, row number drift, select by key, friction-scan --prompt"
topic: friction-scan
feature: ""
created: 2026-12-17
verified: 2026-12-31
anchors: [{file: "lib/friction-scan/scan.mjs", pattern: "key: shortHash\\(groupKey\\)"}]
source_session: "2026-12-17-fix-674-friction-rows-to-paste-ready-prompts"
related: ["S001"]
---

# A rerun on a session's own transcript sees a different file

session-complete scans the session that is still running. Every tool call between two runs of the scan adds entries, so rows can cross a threshold or change their order. Several rows can also share one Pattern ("repeated Bash error"), because rows are grouped by the error and not by the pattern.

**Source**: #674 / PR #678. In review, `--prompt=<n>` returned another row after one more transcript entry. Then a `--pattern` guard passed for the wrong row, because two rows shared the same Pattern.
**Implication**: when a skill picks a result from one run and acts on it in a later run, use a key built from what the result groups (`--prompt-key`). Do not use a row number or a display label. When the script can filter by time, also pass the first run's last entry time (`--until`, #1008), so counts match too. Entries written late with an earlier time still get through.
