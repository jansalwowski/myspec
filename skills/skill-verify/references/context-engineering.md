# Context Engineering

Read by skill-verify step 7, after the Structural Completeness table. These rows check what the skill puts in the agent's context: what it shows, how high it pitches a rule, and what it asks a subagent to send back. Report each finding with Category `Context engineering: <row>`.

Rows: [Canonical examples](#canonical-examples) · [Good/bad pairs](#goodbad-pairs) · [Altitude](#altitude) · [Positive phrasing](#positive-phrasing) · [Filler and redundancy](#filler-and-redundancy) · [Analogy frame](#analogy-frame) · [Subagent dispatch contract](#subagent-dispatch-contract)

## Canonical examples

**Severity:** Medium

**Satisfied by:** a step whose output has a quality bar (a finding, a description, a commit message, a test name) shows 1 to 3 worked examples that differ from each other in length, topic and shape. A model follows a few good examples more reliably than a long list of rules.

**Flag when:** the bar is a list of edge-case rules with no example. Flag also a single example: the model copies its surface (length, topic, wording) into every output. Two examples that differ only in their nouns count as one.

**Not a finding:** an output whose shape a template fixes. That is the "REQUIRED field or slot" form in `guidance-form-rules.md`. The exemption covers the fixed parts only. A free-text slot in the template (`[brief explanation]`, "2-3 sentences on the risk") still needs an example when the step states a quality bar for its content: the template fixes where the text goes, not what good text says. A slot whose only constraint is its type or length (`[date]`, `[file path]`, "one line") needs none.

```text
✗ A finding names the file, cites a line, stays under 25 words, avoids vague words, does not speculate, states a severity, ...
✓ | High | Validation step | — | The workflow ends at "write config.yaml" and nothing parses the file |
  | Low  | Anti-Pattern #13 | 41 | "NEVER" with no reason; the rule beside it is not being missed |

✗ **Risk:** [2-3 sentences: what could break for users, and how likely it is]
✓ **Risk:** [2-3 sentences: what could break for users, and how likely it is]
  e.g. "Invoices issued before the migration keep the old rounding, so totals on reprints can differ by 1 cent. Only reprints are affected, about 40 a month."
```

## Good/bad pairs

**Severity:** Medium

**Satisfied by:** a ✗/✓ pair next to each quality bar the skill states for something it produces (findings, descriptions, commit or PR messages, names). The ✗ side is the plausible wrong answer, not a strawman. A contrasting pair shows the boundary that an adjective leaves open (Contrastive CoT, arXiv 2311.09277: demonstrations with both a valid and an invalid answer beat valid-only ones).

**Flag when:** the bar is stated in adjectives ("specific", "concise", "actionable") and no pair shows it. One pair can satisfy this row and Canonical examples together; report a missing pair once, under the row its fix changes.

```text
✗ Write a specific, trigger-oriented description.
✓ ✗ description: "Helps with release notes."
  ✓ description: "Use when a tagged version needs release notes from merged PRs. Do NOT use for the in-repo CHANGELOG."
```

## Altitude

**Severity:** Medium

**Satisfied by:** one guiding rule and its reason, so the agent can apply it to a case nobody listed. Specific cases appear only as examples of the rule.

**Flag when:** the guidance sits too low or too high.
- Too low: an if-else chain of hardcoded cases (file names, error strings, tool names) that are instances of one rule. The agent handles the listed cases and guesses on the next one.
- Too high: guidance that assumes context the agent does not have ("handle errors appropriately", "follow our usual style").

**Already covered:** real workflow forks written as prose are "Decision tree explicit" (`structural-completeness.md`), and a predicate table is the right form for them. Flag here only when the branches are instances of one rule.

```text
✗ If the file is package.json, check scripts. If it is pyproject.toml, check [project.scripts]. If it is composer.json, check scripts. If it is a Makefile, ...
✓ Check each command against the manifest that defines it (package.json, pyproject.toml, composer.json, Makefile, ...): a command the manifest does not define fails at run time.
```

## Positive phrasing

**Severity:** Medium

**Satisfied by:** each "don't", "never" or "avoid" rule also says what to do instead, in the same sentence or the next one. A bare prohibition names the unwanted act and gives the agent no next action.

**Flag when:** a prohibition leaves the agent without a replacement action, and that action is stated nowhere else in the skill.

**Not a finding:**
- a prohibition list (a `## Rules` or "Never" section) whose items each point to the step that holds the positive action ("see step 4"), or sit in a section that names those steps. Do not ask for the action to be restated beside the prohibition: the copy would fail Filler and redundancy. Precedence: when the action already lives in a workflow step, Filler wins and the prohibition only needs the pointer. A list item with no pointer, whose action you did find in a step, is a Low finding asking for the pointer, not a restatement.
- a prohibition with no replacement action to give: the wanted behavior is to leave the thing alone ("never write to `.claude/settings.json`: the plugin wires the hooks", "nothing to write here when no task failed"). The reason is what the rule needs, and Anti-Pattern #13 owns a missing reason.

**Already covered:** Anti-Pattern #15 flags a prohibition list used against a shaping failure and asks for a recipe. This row is narrower and covers any single prohibition, discipline rules included: "never skip the review" stays a prohibition and gains its action ("run it before the commit; if it cannot run, report BLOCKED").

```text
✗ Don't use markdown headers in the commit message.
✓ Write the commit message as a subject line and plain paragraphs: git log shows headers as literal # signs.

✗ (finding) "Never skip the phase review" in ## Rules has no replacement action. (Step 4 already says to run it before the commit.)
✓ (finding) "Never skip the phase review" in ## Rules: add "(step 4)" so the reader finds the action; do not restate it.
```

## Filler and redundancy

**Severity:** Low. Medium when two statements of one rule disagree.

**Satisfied by:** each rule stated once, at the step that uses it; other places point to it. Every sentence carries an instruction or a fact the agent acts on.

**Flag when:** the body has hedges ("generally", "you may want to", "it is usually a good idea"), a rule stated in two or more places, a recap section, or a sentence that would change no run if deleted. Each token loads on every invocation and competes with the rules that matter, and a restated rule drifts until its copies disagree.

**Already covered:** Anti-Pattern #12 owns "Remember" and "Bottom line" recaps and persuasion; #14 owns tutorials the model already knows. Report a recap here only when it restates rules. Step 9's caution holds: a guard rule repeated at its point of use in a discipline skill can be load-bearing, so tag its cut `[requires confirmation]`.

```text
✗ It is generally a good idea to run the tests before committing, as this helps catch issues early. Remember: tests first!
✓ Run the tests before each commit.
```

## Analogy frame

**Severity:** Low

**Satisfied by:** a skill that uses a frame (it tells the agent to act as a familiar role, or to treat its output as a familiar artifact) and says in one line where the frame stops applying. A model reasons better when it recalls a familiar case (Analogical prompting, arXiv 2310.01714), but it also brings the frame's other habits along.

**Flag when:** the skill uses a frame and never says where it stops. The agent then carries the frame's other habits into places the skill did not mean (a "senior reviewer" also comments on naming and style; "teams that cannot talk" never ask anyone, but this skill should still ask the user). Quote the frame and name the habit that leaks.

**Not a finding:**
- a rule list with no frame, however many rules it has and however familiar the role it describes. Most review and audit skills are five or more rules for a familiar role, and they work. A missing frame is not a defect.
- a rule list that guards a rule under pressure. That is Rationalization coverage, and a frame does not replace a gate.

**Optional note:** when a long rule list keeps missing cases its rules never named, you may suggest a frame in the report's notes, below the findings table: one line, with the frame and where it would stop. Never add it to the findings table or count it.

```text
✗ Review the diff as a strict senior engineer would.
✓ Review the diff as a strict senior engineer would. The frame stops at style: report only correctness findings, never naming or formatting.
```

## Subagent dispatch contract

**Severity:** High

**Satisfied by:** every prompt the skill sends to a subagent (inline in SKILL.md, in `references/`, or in a shared prompt template it names) states a return size cap and a return format (named fields, a table shape, a status vocabulary, or a schema).

The cap may be a number (a word, line or item limit) or a structure. A structure counts as a cap when every part of the report has a length set by its input or by a fixed shape: "one line per requirement ID", "one row per finding: file:line, severity, one sentence", a fixed table, a status line, together with "no preamble, no narration". A section of free prose has no such bound ("What you implemented", "Files changed (with git diff summary)", "Any concerns"), so a report with one fails the cap even when its other sections are bounded.

**Flag when:** either part is missing. With no cap the subagent returns its whole exploration and the controller's context pays for it, which removes the reason to dispatch. With no format the controller reads prose and guesses the status.

**Scope:** prompts this skill's files hold. When the skill dispatches a named agent (`subagent_type: <name>`) whose definition file holds the report contract (`agents/<name>.md` in a plugin, `.claude/agents/<name>.md` in a project), read that file's report section before flagging: the definition's cap and format count for the dispatch. Auditing the agent definition itself, and prompts in Workflow scripts (`workflows/*.js`) and in templates shared across skills, is cross-file work that doctor surface B owns.

```text
✗ Dispatch a subagent to find how the payment module retries failed charges and report back.
✓ Dispatch a subagent to find how the payment module retries failed charges. Return at most 15 lines:
  STATUS: DONE | BLOCKED, then one line per finding as `file:line: what it does`, then a NEED: line for anything that blocked you.

✗ Report: Status (DONE | BLOCKED); what you implemented; files changed (with git diff summary); any concerns.
✓ Report, no preamble: Status (DONE | BLOCKED); one line per file changed as `path: +added/-removed`; one line per check as `command: exit code`; at most 5 concerns, one line each.
```
