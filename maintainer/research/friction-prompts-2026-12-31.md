---
title: "Friction report: from one prompt per row to one prompt per fix"
created: 2026-12-31
---

# Friction report: one prompt per fix

Shipped in PR #1008 (#1003, #1006, #1007). Read this before you change how `lib/friction-scan/scan.mjs` groups rows or prompts, or step 7 of `skills/session-complete/SKILL.md`. User docs: `docs/friction-report.md`.

## Question

The report often offered many prompts that were almost the same. Why, and how should they be grouped?

## Causes

1. **Rows were split by details.** The key held the tool name, the worktree path and the exact error text. One message over Bash, Edit, Write and Read was 4 rows.
2. **Each row had its own prompt.** #784 and #785 only added notes about related rows, and those notes never covered tool errors.
3. **Rows that need no fix got a full root-cause prompt.** Examples: a correct refusal by Claude Code, or a call that only had to be repeated.
4. **The opposite problem also existed.** One row could hold two causes. In one session, 10 worktree refusals were 4 git commands outside the worktree and 6 calls by subagents that could run no shell command at all.

## Measurements

Input: 1,356 to 1,357 local main transcripts over 200 KB, with their subagent transcripts. 60 of them had at least one prompt, and 11 had 4 or more. The numbers below are for those 11.

| Grouping | Prompts | Most in one session |
|---|---|---|
| One per row (before) | 107 | 27 |
| Simulated: merge the same message or hook | 92 | 18 |
| Simulated: also merge error families (zsh globs, missing files) | 84 | 16 |
| Simulated: one per fix target | 49 | 9 |
| Shipped | 45, of which 26 recommended | 7 |

In the shipped version, each row with evidence is in exactly one prompt, and no session is newly reported. Two sessions are no longer reported: blocks by two different hooks had been added together to reach the threshold of 3.

Limits of the data: one person's sessions, most of them from a few projects. The error families were written by hand.

## Decisions

| Idea | Decision | Reason |
|---|---|---|
| Group prompts by what a fix would change | Yes | The only grouping that cut the number by more than a quarter |
| Group by hook alone | No, by hook and owner | `verify-before-stop.sh` blocks for myspec, the install and the project's tests |
| One prompt for all `setup` rows | Yes | One `/myspec:update` usually fixes them all |
| Error families in the row key | No | Tool errors share a prompt anyway, and the families would turn single mistakes into new rows |
| Hide rows that need no action | No, mark the prompt optional | In the session above, 6 of 10 refusals in one row had a real cause |
| One prompt for all hooks with no recorded script | Two: hooks that block, hooks that failed to run | One prompt mixed a lint hook that failed 1,750 times with guards that worked as intended |
| Leave out friction from the wrap-up | No, freeze the scan with `--until` | Wrap-up friction found a real bug before (#908) |
| Search for existing issues once, before printing | No, each prompt still does it | A prompt can be used days later |
| Let a model group the rows | No | The report uses fixed rules and no tokens, and a wrong owner sends the user to the wrong repository |

## Checks

- **Real use.** A fresh session got the optional prompt of a real session with 3 rows. It kept the rows apart, judged two as needing nothing, and traced the third to a main session that entered a worktree while its agents were running (P003). It also showed that error text cut at 200 characters lost the useful part, so a one-line error now keeps 600.
- **Mutations.** 12 key lines were turned off one at a time. Two survived at first and got tests. The suite now fails for each of the 12.
- **Independent review.** 7 findings. The largest: hook names were still wrong behind variables, flags, quotes and runners, and a wrong name now merges two hooks into one prompt.
- **Evals.** No case was kept. Two versions passed 2 of 2 on the old and on the new skill text, because the report's footer already tells the model what to do. An A/B against the old text showed this for little cost, before the case joined the suite.

## Known limits

- `--until` filters by timestamp. An entry that Claude Code writes late with an earlier time can still raise a count, mostly while a subagent is running.
- Many PreToolUse blocks do not record their script, so blocks by different project hooks can share a prompt.
- The threshold counts per hook. Two hooks that fail for one reason, such as a timeout, are not added together.
- The grader `says-nothing-saved` of `handback-session-complete-twice` rejects a right answer with bold text ("saved **no memories**"). Not fixed here.

## If the number of prompts grows again

Measure before you add a rule: run the old and the new `analyze()` on the same transcripts, compare `prompts`, check that each row with evidence is in exactly one prompt, and read every prompt that holds several rows.
