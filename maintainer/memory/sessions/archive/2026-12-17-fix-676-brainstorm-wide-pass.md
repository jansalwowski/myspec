---
session_id: 58d5a906-38ea-4de4-a469-bc6ac285744b
topic: "Fix #676 brainstorm wide pass"
feature: ""
mode: implementation
started: 2026-12-17 11:30
status: completed
auto_created: true
worktree: "fix-676"
---

# Session 58d5a906 — Fix #676 brainstorm wide pass

## Context
Auto-created on a Bash write: `cd /Users/jansalwowski/public_html/myspec/.claude/worktrees/fix-676/evals && for c in brainstorm-wide-pass brainstorm-wi`. Refine topic, feature, and mode as the work crystallizes.

## Log

| # | Action | File(s) | Result | Attempt | Type | Note |
|---|--------|---------|--------|---------|------|------|

## Insights

## Outcome
- **What worked**: PR #680 (merged as 2b2b9a2) adds a wide pass to brainstorm's Generate mode: name 3 angles, at least 5 ideas per angle, show only merged clusters, pick nothing, all in one context. New eval `evals/brainstorm-wide-pass`: names-angles 0 of 4 replies before the change, 6 of 6 after (Sonnet). Follow-up #681 asks for a grader that can see anchoring.
- **Root cause**: Generate mode had no structured wide-pass step. "Multi-persona (parallel)" in techniques.md said to generate from distinct viewpoints but not how, so "go wide" gave one long list with no named angles.
- **Key insights**:
  - The issue asked for 3 subagents. A fold pair (Sonnet, 3 runs an arm) said fold-candidate: 2 of 3 at $0.66 a run against 3 of 3 at $0.12 inline. The maintainer chose the one-context version.
  - fold-compare.mjs cost includes judgeCostUsd; subagent transcripts are long, so the judge inflates the ratio (7.3x with grading, 5.4x run cost alone).
  - A prompt that starts with `/myspec:<skill>` loads the skill with no Skill tool call, so a skill-fired grader always fails there (README "Adding a case" step 2 already says to leave it out).
  - An llm trace grader can miss tool calls when the trace excerpt is cut; let a tool_used grader own any count.

## Extraction Candidates
1. [procedural, saved as P013] When an issue asks a skill to start subagents, build and run the fold pair before opening the PR.
2. [semantic, saved as S005] fold-compare.mjs cost per run includes the judge's cost; report the run cost separately.

## Files touched
<!-- Appended by mark-code-changed.sh; this is how a skill recognises its own session -->
- `.claude/worktrees/fix-676/evals/brainstorm-generate-no-fanout/fixture.sh`
- `.claude/worktrees/fix-676/evals/brainstorm-wide-pass-inline/fixture.sh`
- `.claude/worktrees/fix-676/evals/brainstorm-wide-pass/fixture.sh`
