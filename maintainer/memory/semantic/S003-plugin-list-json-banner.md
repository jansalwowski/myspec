---
id: S003
type: semantic
hook: "claude plugin list --json, jq parse error, company license banner line"
topic: claude-code
feature: ""
created: 2026-12-07
verified: 2026-12-07
anchors: [{file: "skills/skill-verify/SKILL.md", pattern: "skip any banner line before the JSON"}]
source_session: "2026-12-07-triage-fix-batch-skill-verify"
related: []
---

# `claude plugin list --json` can print a banner line before the JSON

In the company Claude Code build, `claude plugin list --json` prints a "Company license (...)" line before the JSON array, so `jq` fails with a parse error.

**Source**: the #635 work on skill-verify step 1 (2026-12-07). `sed -n '/^\[/,$p'` before `jq` fixed it.
**Implication**: a skill or script that parses this output must skip lines before the first `[`. skill-verify step 1 says so.
