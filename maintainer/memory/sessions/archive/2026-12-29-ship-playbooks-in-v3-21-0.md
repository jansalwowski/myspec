---
session_id: 072029fb-ecf5-4f37-b9db-fafe86d7c11b
topic: "Ship playbooks in v3.21.0"
feature: ""
mode: implementation
started: 2026-12-29 16:59
status: completed
auto_created: true
worktree: "pb-sync"
---

# Session 072029fb — Ship playbooks in v3.21.0

## Context
Auto-created on a Bash write: `cat > /private/tmp/claude-502/s/907625344798/scratchpad/omx.txt <<'EOF'     const atMax = (e) => e.max && (run.loops[`${`. Refine topic, feature, and mode as the work crystallizes.

## Log

| # | Action | File(s) | Result | Attempt | Type | Note |
|---|--------|---------|--------|---------|------|------|

## Insights

## Outcome
- **What worked**: Colleague feedback became #902 (bugfix and docs-after-code playbooks, a brainstorm start for modification, a test for two runs in two worktrees). Main v3.20.0 was synced into feat/playbooks through #956. The fixes from the review of #961 went in as #962. #961 merged into main, and v3.21.0 was released: CI green, macOS check 98 of 98 suites, eval verdict no-change, the user ran the atomic push. Follow-up issues #966, #967 and #968 are open for 3.22. The old rc notes point to v3.21.0.
- **Root cause**: The sync PR (#956) needed 6 /code-review rounds. Main's new skill behaviours broke the playbook graphs without any merge conflict. The new behaviours were "Add to the spec", which runs feature-update inside tech-spec-review, the route: quick features that have no tech-spec.md, and the NEEDS FIXES "Stop here" in the final review. Each round fixed one layer of edges, and the next round found the paths those fixes opened. The fixes were: a draft gate per doc, a recheck node, --no-review on the writer nodes, and a separate reupdate node.
- **Key insights**:
  - Before merging a sync into a branch that orchestrates skills, list main's new options, hand-offs and verdicts, then walk every playbook edge against them. A clean merge says nothing about them.
  - A trust hash must cover every input the agent acts on. #962 took 4 rounds to get there: args, edge conditions, max and on_max, start, and the body. The confirmation must print the file with cat -n, never an agent's retelling.
  - Local full-suite runs with 6 suites in parallel under a 15-minute alarm give false failures (exit 142). guard-worktree-context, no-jq, no-jq-stop-gate and eval-project-instructions each take 2 to 6 minutes on their own. Rerun them one at a time before calling a failure real.

## Extraction Candidates
- [procedural] A main sync into an orchestration branch: check main's new skill options and hand-offs against every playbook edge (anchor skills/playbook/references/run.md)
- [procedural] A trust or confirmation hash covers every input the agent acts on, and the confirmation prints the file mechanically (anchor lib/playbook-state.mjs)
- [episodic] Playbooks released in v3.21.0 after 3 postponements; a colleague's review shaped bugfix and docs-after-code; 3.22 issues #966 to #968

## Files touched
<!-- Appended by mark-code-changed.sh; this is how a skill recognises its own session -->
- `lib/playbook-state.mjs`
- `lib/playbook-extract.mjs`
- `lib/tests/playbook-extract.test.sh`
- `lib/playbook-view.mjs`
- `lib/tests/playbook-view.test.sh`
- `lib/tests/playbook-state.test.sh`
