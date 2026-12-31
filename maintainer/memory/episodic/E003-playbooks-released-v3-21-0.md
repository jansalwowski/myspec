---
id: E003
type: episodic
hook: "playbooks released v3.21.0, postponed 3 times, colleague feedback, bugfix and docs-after-code playbooks, 3.22 issues 966 967 968"
date: 2026-12-29
feature: ""
outcome: success
persistent: false
source_session: "2026-12-29-ship-playbooks-in-v3-21-0"
related: ["P021", "P022"]
---

# Playbooks released in v3.21.0

**Context**: Playbooks were built on `feat/playbooks` and went through 10 pre-releases, v3.17.0-beta.1 to rc.3. Main shipped its own minors in the meantime, so the target moved from 3.17 to 3.18, 3.19, 3.20 and then 3.21.

**Decision**: A colleague reviewed the design against 289 real skill calls from their own work. Most of that work was modifications, bug fixes, docs written after the code, and work driven by subagents. Five points shipped (#902): the `bugfix` and `docs-after-code` playbooks, a brainstorm start for `modification`, and a test for two runs in two worktrees. Three points change who decides, so they became issues for 3.22: #966 (an agent starts a run), #967 (a node in a new context), #968 (a PR when done). Main v3.20.0 was synced in (#956), the review findings of #961 were fixed (#962), and #961 merged.

**Outcome**: v3.21.0 was released on 2026-12-29. The eval verdict was no-change (about 19.81 USD), the macOS check passed 98 of 98 suites, and the user ran the atomic push. The v3.17.0-rc notes now point to v3.21.0.

**Consequence**: #966 and #968 shipped in v3.22.0 (2026-12-30, #973); #967 is blocked. Every test round ran on a small app. A test guide for a real, large feature is the last section of the shared feedback doc, and its results are pending. Read them before more playbook design work.
