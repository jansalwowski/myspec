---
id: P017
type: procedural
hook: "eval prompt wording, max_turns cap, trigger case fails on Haiku, don't write any files, case fails or passes for the wrong reason, single-run baseline, read traces before blaming the plugin"
polarity: negative
feature: ""
created: 2026-12-27
validated: 2026-12-27
validation_count: 1
triggers: [Reached maximum number of turns, trigger case 0/3 then 3/3, regressed case in release-check, was P now FFF, new eval prompt, near-miss case, visual-questions-auto]
not_for: [a case whose skill or rule changed since the baseline, cases that test how the agent handles a user limit]
anchors: [{file: "evals/visual-questions-auto/prompt.md", pattern: "Ask me which one I want\\.$"}]
related: [P007, P011]
---

# Do not let an eval prompt forbid what the tested behavior needs

## Procedure (Do This)
1. When you write a prompt, list what the behavior needs: files, a server, a commit. Remove each sentence that forbids one of them.
2. When a case fails, read what the agent says in all failed traces before you name a cause or file an issue.
   A trace that ends at `max_turns` while the agent still reads files shows the cap, not the skill: raise `max_turns` in a scratch copy first.
3. Run the case 8 times on the old and the new version. The same rate on both is not a regression.
4. Change only the suspect sentence in a scratch copy and run it 8 times again.
5. Fix the near-miss cases with the same sentence too.
6. **Verify**: the case passes every run without the sentence, and the near-miss cases still pass.

## Why This Works
The agent obeys the user first. A stray limit makes a trigger case fail, and gives a near-miss case a wrong reason to pass.

## What Fails (Reference Only)
- ✗ Trusting a baseline of 1 run: `visual-questions-auto` was `P` on v3.17.0 and `FFF` on v3.18.0, but both versions passed 2 of 8.
- ✗ Telling the maintainer that the setting was broken before reading the traces. Most of them said that the screen was not opened because of "don't write any files yet".
- ✓ Without that sentence: 8 of 8 (#907).
- ✗ `trigger-memory-optimize` on Haiku looked like a skill problem (3/3, then 0/3, then 3/3). Haiku read the files first: 3 of 6 at 2 turns, 6 of 6 at 10 (#917).

## Verification
- [ ] No sentence in the prompt forbids a step of the tested behavior
