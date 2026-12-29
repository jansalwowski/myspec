---
title: "Principles for building myspec"
purpose: "Research rules for changing myspec itself, with sources and good/bad pairs"
updated: 2026-12-04
---

# Principles for building myspec

Rules for changing myspec itself. Each rule has a source and one ✗/✓ pair. For reviewing one skill's text, use the skill-verify checklist: [context-engineering.md](../skills/skill-verify/references/context-engineering.md). This file links to its rows and does not repeat them.

Sources:
- [CE] Anthropic, [Effective context engineering for AI agents](https://www.anthropic.com/engineering/effective-context-engineering-for-ai-agents)
- [BEA] Anthropic, [Building effective agents](https://www.anthropic.com/engineering/building-effective-agents)
- [TOOLS] Anthropic, [Writing effective tools for agents](https://www.anthropic.com/engineering/writing-tools-for-agents)
- [CCOT] Chia et al., [Contrastive Chain-of-Thought Prompting](https://arxiv.org/abs/2311.09277)
- [AP] Yasunaga et al., [Large Language Models as Analogical Reasoners](https://arxiv.org/abs/2310.01714)

## Context engineering

**1. Always-loaded text holds pointers. Details load when needed.** [CE: "just in time" context]
Every line of `AGENTS.md`, a rule file or a skill description is paid in every session.
```text
✗ AGENTS.md: a 20-line account of how the 2.0 trim went
✓ AGENTS.md: "Breaking-change plans: maintainer/research/index.md"
```

**2. Write each rule at the right altitude.** [CE: "the right altitude"] See the checklist row [Altitude](../skills/skill-verify/references/context-engineering.md#altitude).

**3. A subagent returns a short result in a fixed format.** [CE: sub-agent architectures] See the checklist row [Subagent dispatch contract](../skills/skill-verify/references/context-engineering.md#subagent-dispatch-contract).

**4. State each rule once and point to it from other places.** [CE: minimal set of information] See the checklist row [Filler and redundancy](../skills/skill-verify/references/context-engineering.md#filler-and-redundancy).

## Building effective agents

**5. Use the simplest form that works.** Use a numbered step before a new skill, and a new skill before a workflow script. Add a layer only when an eval shows a gain. [BEA: "start with simple prompts"]
```text
✗ A new orchestrator skill for a fixed 3-step flow
✓ Three numbered steps in the skill that already owns the flow
```

**6. A gate lives in the controller and never in an optional path.** A session without workflows loses speed, not checks (maintainer/conventions.md "Workflow scripts are Claude Code only"). [BEA: workflows vs agents]
```text
✗ workflows/x.js runs the review and the skill trusts its verdict
✓ the skill runs the review; the workflow only runs it faster
```

**7. Read ground truth from the environment at each step.** Use the exit status and the files on disk, not the model's report. [BEA: "ground truth from the environment"]
```text
✗ "the agent said tests pass" → mark the task done
✓ the test command exits 0 → mark the task done
```

## Writing tools for agents

Hooks, `lib/` scripts and their block messages are tools. A model reads their output.

**8. Output says what to do next.** [TOOLS: actionable error responses]
```text
✗ blocked (exit 2)
✓ blocked: this edit targets the main checkout while the session works in a worktree. Edit <worktree>/src/a.ts instead.
```

**9. Return only high-signal output, and say what was cut.** [TOOLS: token efficiency]
```text
✗ print all 400 lines of the scan
✓ 3 findings, worst first; "397 lines clean, run with --all to list them"
```

**10. A name or description tells the agent when to call the tool and when not to.** [TOOLS: namespacing, descriptions] See maintainer/conventions.md "Skill quality".
```text
✗ description: "Handles memory."
✓ description: "Use when debugging or researching a past decision; searches project memories. Do NOT use for first-time work with no prior context."
```

**11. Test a tool with real tasks before you trust it.** Screen an eval first; when the screen is inconclusive, use 15 runs a side, not 3 ([P007](./memory/procedural/P007-eval-ab-needs-15-runs.md)). [TOOLS: evaluation-driven development]

## Good/bad pairs

**12. Show a quality bar as a ✗/✓ pair, not as adjectives.** [CCOT] Checklist rows: [Good/bad pairs](../skills/skill-verify/references/context-engineering.md#goodbad-pairs), [Canonical examples](../skills/skill-verify/references/context-engineering.md#canonical-examples). Maintainer memories and this file follow the same rule.

## Analogy frames

**13. A known frame carries many rules at once. Say where the frame stops.** [AP] Checklist row: [Analogy frame](../skills/skill-verify/references/context-engineering.md#analogy-frame).
```text
✓ maintainer/ is a lab notebook: read it before you change myspec. It is never shipped to consumers.
  The frame stops at the rules: those live in AGENTS.md and the CI checks, not in the notebook.
```
