# Context Engineering

Read by skill-verify step 7, after the Structural Completeness table. These rows check what the skill puts in the agent's context: what it shows, how high it pitches a rule, and what it asks a subagent to send back. Report each finding with Category `Context engineering: <row>`.

Rows: [Canonical examples](#canonical-examples) · [Good/bad pairs](#goodbad-pairs) · [Altitude](#altitude) · [Positive phrasing](#positive-phrasing) · [Filler and redundancy](#filler-and-redundancy) · [Analogy frame](#analogy-frame) · [Subagent dispatch contract](#subagent-dispatch-contract)

## Canonical examples

**Severity:** Medium

**Satisfied by:** a step whose output has a quality bar (a finding, a description, a commit message, a test name) shows 1 to 3 worked examples that differ from each other in length, topic and shape. A model follows a few good examples more reliably than a long list of rules.

**Flag when:** the bar is a list of edge-case rules with no example. Flag also a single example: the model copies its surface (length, topic, wording) into every output. Two examples that differ only in their nouns count as one.

**Not a finding:** an output whose shape a template fixes. That is the "REQUIRED field or slot" form in `guidance-form-rules.md`.

```text
✗ A finding names the file, cites a line, stays under 25 words, avoids vague words, does not speculate, states a severity, ...
✓ | High | Validation step | — | The workflow ends at "write config.yaml" and nothing parses the file |
  | Low  | Anti-Pattern #13 | 41 | "NEVER" with no reason; the rule beside it is not being missed |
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

**Flag when:** a prohibition leaves the agent without a replacement action.

**Already covered:** Anti-Pattern #15 flags a prohibition list used against a shaping failure and asks for a recipe. This row is narrower and covers any single prohibition, discipline rules included: "never skip the review" stays a prohibition and gains its action ("run it before the commit; if it cannot run, report BLOCKED").

```text
✗ Don't use markdown headers in the commit message.
✓ Write the commit message as a subject line and plain paragraphs: git log shows headers as literal # signs.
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

**Severity:** Low (a suggestion)

**Satisfied by:** a frame the agent already knows that carries a set of rules at once, plus one line saying where the frame stops applying. A model reasons better when it first recalls a familiar case (Analogical prompting, arXiv 2310.01714), and the frame covers cases the rule list never named.

**Flag when:**
- a list of five or more rules describes a familiar role (a contract, a code reviewer, an editor, an on-call engineer) and no frame names it. Suggest one.
- a skill uses a frame and never says where it stops. The agent then carries the frame's other habits into places the skill did not mean (teams that cannot talk never ask anyone, but this skill should still ask the user).

**Not a finding:** a rule list that guards a rule under pressure. Keep it; that is Rationalization coverage, and a frame does not replace a gate.

```text
✗ Define every term. Type every API field. List every error code. Leave no TBD. Name the owner of each decision. ...
✓ Write the tech-spec as a contract between two teams that cannot talk: whatever the implementer would have to ask, answer here.
  The frame stops at open questions: those still go to the user, not into assumed terms.
```

## Subagent dispatch contract

**Severity:** High

**Satisfied by:** every prompt the skill sends to a subagent (inline in SKILL.md, in `references/`, or in a shared prompt template it names) states a return size cap (a word, line or item limit) and a return format (named fields, a table shape, a status vocabulary, or a schema).

**Flag when:** either part is missing. With no cap the subagent returns its whole exploration and the controller's context pays for it, which removes the reason to dispatch. With no format the controller reads prose and guesses the status.

**Scope:** prompts this skill's files hold. Prompts in Workflow scripts (`workflows/*.js`) and in templates shared across skills are cross-file, and doctor surface B owns them.

```text
✗ Dispatch a subagent to find how the payment module retries failed charges and report back.
✓ Dispatch a subagent to find how the payment module retries failed charges. Return at most 15 lines:
  STATUS: DONE | BLOCKED, then one line per finding as `file:line: what it does`, then a NEED: line for anything that blocked you.
```
