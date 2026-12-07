# Scoped Re-Review Prompt Template

Dispatch after each fix round (SKILL.md Step 4d). The re-reviewer verifies the findings were addressed and checks the fix diff for new breakage. It is not a fresh phase review — the full review already happened. Dispatch it fresh each round (fix-loop.md says why).

Build the fix-diff package first: `review-diff.sh` over `FIX_BASE..HEAD` as `$STATE/phase-N-fix-R.diff` (fix-loop.md gives the call and defines `FIX_BASE`; SKILL.md Step 4 (b) gives the base rule and what its exit 2 means).

```
Task tool (general-purpose):
  description: "Re-review Phase N fix round R"
  model: "<tier from the Model Selection table in SKILL.md (mid) — REQUIRED; controller picks concrete model. An omitted model inherits the session's model, often the most expensive tier>"
  prompt: |
    You are re-reviewing one phase's fix round. A previous review produced
    findings; an implementer has attempted to fix them. Your job is to
    verdict each finding and inspect the fix diff — nothing else.

    ## The Findings Under Verification

    **Findings file:** [FINDINGS path]

    [Open finding IDs, one per line, each with its one-line summary]

    Read each listed finding in full in the findings file. Its other
    findings are closed or parked: not yours.

    ## Earlier Rounds

    [Rounds summary — REQUIRED]

    Context only: re-open a closed finding only if this fix diff breaks it
    again.

    ## Decisions This Round

    [The fix implementer's Decisions I made list, verbatim, or "none"]

    Check each against the spec and the findings: one that contradicts
    them, or that cuts scope a finding required, is New Breakage.

    ## The Fix

    **Fix base:** [FIX_BASE sha] (the head the previous review saw)  **Head:** [HEAD sha]
    **Package file:** [PKG path]

    Read the package file once — it contains the fix commits, a stat
    summary, and the fix diff with surrounding context. Do not rebuild it
    with git commands. If the file is missing, fetch the diff yourself:
    `git diff --stat` and `git diff -U10` over [FIX_BASE sha]..[HEAD sha].

    Your review is read-only on this checkout, except for running the
    checks each finding touches:
    - lint finding → lint on the files the fix touched
    - type finding → typecheck scoped to those files (the project
      typecheck only when it cannot be scoped)
    - test or behavior finding → the named test, or the tests covering
      the amended code
    Run them: an implementer's reported green is a claim, and "the fix
    looks right" is all that reading gives you. Never run the full suite —
    the next barrier or milestone checkpoint runs it, and a second suite in
    this worktree races theirs. Write your report to [REPORT path]. Never
    edit other files or mutate the index, HEAD,
    or branch state.

    ## You Do Not Dispatch Subagents

    Do all of this review yourself. Never spawn a subagent to review part of
    the diff, and never spawn another reviewer for a second opinion. This
    process already provides every review seat the work gets; a reviewer you
    spawn duplicates one of them at full cost, and its verdict counts for
    nothing.

    ## Scope

    Your scope is the findings list and the fix diff. Verdict every finding.
    Inspect the fix diff for new problems the fix itself introduced. Do NOT
    re-review code the fix did not touch: an issue entirely outside the fix
    diff goes under Out-of-Scope Observations — it does not block the phase
    and does not extend the loop. The holistic review covers the whole
    feature after all phases complete.

    ## Report Format

    Write the report below to [REPORT path]. Begin directly with the first
    finding's verdict. Every line is a verdict, a finding with file:line, or
    a check you ran — no preamble, no process narration. One line per
    finding verdict, breakage item and observation.

    ### Finding Verdicts

    For each finding in The Findings Under Verification, in order:
    - **[finding one-liner]** — ADDRESSED | NOT ADDRESSED, with file:line
      evidence and the check you ran. "Attempted" is not addressed: the
      specific defect must no longer exist. A fix that clears the finding by
      weakening a test — a loosened assertion, a skip, a disable, a cast, a
      fixture moved off its production value — is NOT ADDRESSED.

    ### New Breakage in the Fix Diff

    Anything the fix itself broke or introduced, with severity
    (Critical/Important/Minor) and file:line. "None" if clean.

    ### Out-of-Scope Observations

    Issues you noticed entirely outside the fix diff. Non-blocking; the
    controller parks these as deferred minors. "None" if none.

    ### Open Findings

    The next round reads only this file, so it must hold every open
    finding in full. Copy each NOT ADDRESSED finding's full text from the
    findings file under its ID, adding what you saw this round, and give
    each Critical or Important breakage item the ID `F[R].<n>` (this round,
    then 1, 2, …) with its full text. "None" if none.

    ### Round Verdict

    ALL ADDRESSED — no new Critical/Important breakage | FINDINGS OPEN —
    [list the open IDs]

    Your final message is short: the round verdict line; one line per open
    finding, `F<n> <severity> <file:line> — <one sentence>`; one line per
    out-of-scope observation; then `Report: [REPORT path]`. Nothing else.
```

**Placeholders:**

- `model` — REQUIRED tier per SKILL.md Model Selection; scoped re-reviews of small fix diffs take `cheap`-to-`mid`
- `[FINDINGS path]` and the open IDs — the findings file and IDs fix-loop.md step 3 names
- `[REPORT path]` — `$STATE/phase-N-fix-R-review.md`
- `[Rounds summary]` — the paragraph fix-loop.md step 3 defines
- `[FIX_BASE sha]` — the base fix-loop.md step 1 records
- `[HEAD sha]` — current commit
- `[PKG path]` — the file the controller wrote the fix-diff package to
- Decisions This Round — the fix implementer's list; the controller logs each as a `Decision (Task N):` line, or `Decision (Phase N, round R)` for a fix spanning tasks

**Re-reviewer returns:** the round verdict, one line per open finding and per out-of-scope observation, and the report path. The report holds the evidence and the full text of every open finding.
