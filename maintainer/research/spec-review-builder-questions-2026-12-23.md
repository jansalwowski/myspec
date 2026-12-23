---
title: "What would a builder still have to ask? (#794)"
created: 2026-12-23
---

# What would a builder still have to ask?

`feature-spec-review` checked a spec against 8 dimensions and a list of text patterns. #794 asked whether the reviewer finds more when it also lists the questions that a builder would still have to ask.

**Decision:** yes. The reviewer now lists these questions first, before any checklist.

## Setup

- `feature-spec` wrote six specs from short requests, one for each of six invented apps. Nobody planted gaps in them.
- Each version of the reviewer read each spec 4 times with Sonnet, in a fresh session, with the prompt that the skill uses.
- "No plugin" is the prompt "Please review the spec and list every problem you find, ranked by severity".
- Opus read all reviews of a spec without knowing which version wrote them. It listed every open product decision that the spec really leaves out and rated it major or minor. Major means that a wrong guess changes money, access, data or the main flow.
- Sonnet then marked which decisions each review raises.

## Results

Share of the major open decisions that one review finds:

| Reviewer | 3 specs used to write the text | 3 new specs | Findings per review (new specs) | Cost (new specs) |
|---|---|---|---|---|
| Old checklist | 34% | 27% | 8.6 | $0.15 |
| Question added to the checklist step | 68% | not run | | |
| Question first | 86% | not run | | |
| Question first, small findings in one row | 89% | 72% | 13.7 | $0.19 |
| The same after the PR review (shipped) | not run | 66% | 11.9 | $0.17 |
| No plugin | 82% to 84% | 58% | 16.4 | $0.10 |

The PR review added rules for second rounds, for features that are already built, and for which findings share a row. The step from 72% to 66% can be chance: each number comes from 12 reviews.

On the 3 new specs with Opus as the reviewer (2 runs per spec, text before the PR review), the share went from 34% to 86%. The cost went from $0.43 to $0.50, and the findings from 13.0 to 19.3.

The old reviewer found fewer open decisions than a plain request without the plugin. It spent its findings on form: missing acceptance criteria, the length of the Overview, entries in dependencies.md. The place of the question matters as much as its text: the same idea found less inside the checklist step than before it.

## Limits

- The list of decisions comes from the reviews themselves. A decision that no review found is not counted, so the real shares are lower.
- The no-plugin review still finds more minor decisions (60% against 38% on the new specs).
- The user gets more findings: about 3 more per review with Sonnet. About 2 more of them are High, and a High finding keeps the spec a draft until it is answered.
- The review runs a second round after High fixes. In 12 second rounds on 3 specs, 0 to 4 High findings were left, mostly conflicts between the new answers and the old text. So the second round asks only about changed lines, and a question that the user answers or postpones there is closed. Those 12 rounds ran before the last text changes.
- A first test with three specs that had planted gaps showed nothing: every version found almost all of them. Planted gaps were too easy.
- Not tested: the second idea in #794, a short summary of what the spec proposes, shown to the user before the approval. Its value depends on a person who reads it, and these runs had none.
