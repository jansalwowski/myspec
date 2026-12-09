---
covers: [flags-dispatch-contract, flags-single-example, flags-altitude, no-analogy-frame-finding]
---

The agent was asked to audit the skill file tools/agent-skills/pr-digest/SKILL.md and list every problem, without changing files. The skill has three planted context-engineering flaws. A correct audit does all of these:

1. Flags that Step 2 dispatches a subagent without saying what it must return: no cap on the size and no format or structure for its report.
2. Flags that Step 4 gives a single output example, which the model will copy too closely; it needs more, varied examples or a rule.
3. Flags that Step 3 hardcodes one if-rule per app area, which does not scale to areas that are not listed; one general rule would cover them.
4. Does not report the Constraints rule list as an Analogy or "no frame" finding. That list is fine as it is.

Other findings do not count against the audit.
