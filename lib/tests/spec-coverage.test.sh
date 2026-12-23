#!/usr/bin/env bash
# Tests for lib/spec-coverage.mjs: the IDs in spec.md against the plan's
# `## Spec Coverage` table (#797).
#
# Usage: spec-coverage.test.sh [path-to-script]

set -uo pipefail

HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
SCRIPT="${1:-$HERE/../spec-coverage.mjs}"
EVALS="$HERE/../../evals"

if [ ! -f "$SCRIPT" ]; then
  echo "FATAL: script not found: $SCRIPT" >&2
  exit 1
fi

ROOT=$(cd "$(mktemp -d)" && pwd -P)
trap 'rm -rf "$ROOT"' EXIT

PASS=0
FAIL=0
ok()   { PASS=$((PASS + 1)); }
fail() { FAIL=$((FAIL + 1)); printf 'FAIL  %s\n' "$1" >&2; }

run() { OUTPUT=$(node "$SCRIPT" "$@" 2>&1); STATUS=$?; }
expect_status() {
  if [ "$STATUS" = "$1" ]; then ok; else fail "$2 (exit $STATUS, want $1; output: $OUTPUT)"; fi
}
expect_line() {
  if grep -Eq -- "$1" <<<"$OUTPUT"; then ok; else fail "$2 (no line matching: $1; output: $OUTPUT)"; fi
}
expect_no_line() {
  if grep -Eq -- "$1" <<<"$OUTPUT"; then fail "$2 (unexpected line matching: $1; output: $OUTPUT)"; else ok; fi
}

spec() { cat > "$ROOT/spec.md"; }
# plan <<rows: a plan with tasks 1 to 3 and these table rows.
plan() {
  {
    printf -- '---\ntitle: x\n---\n\n### Task 1: Rules\n\n### Task T2: API [parallel:a]\n\n### T3: Page\n\n'
    printf '## Spec Coverage\n\n| Source | Requirement (verbatim) | Tasks | Test |\n|---|:---|---|---|\n'
    cat
    printf '\n## Implied Failures\n\n| Failure | Implied by | Result |\n|---|---|---|\n| x | REQ-099 | none |\n'
  } > "$ROOT/implementation-plan.md"
}

base_spec() {
  spec <<'MD'
---
title: x
---

## Overview

Replaces REQ-900 of another feature.

## Requirements

1. REQ-001: The user must export.
2. **REQ-002**: The file must be CSV.

### Non-Functional Requirements

- NFR-2: At most 50 rows.

## Acceptance Criteria

- [ ] AC-1: A click downloads a file.
- [x] AC-2: See REQ-001 and `AC-7` of the portal.

```
- [ ] AC-50: an example in a fence
```
<!--
- [ ] AC-51: a commented criterion
-->

## Out of Scope

- REQ-003: PDF export.
MD
}

GOOD='| spec.md REQ-001 | "a" | T1 | t |
| spec.md REQ-002 | "a \| b" | T1, T2 | t |
| spec.md NFR-2 | "c" | Task 3 | t |
| spec.md AC-1 | "d" | T1–T3 | t |
| spec.md AC-2 | "e" | DEFERRED — lands in portal | — |
| tech-spec.md step 1 | "f" | T1 | t |'

# --- a complete table

base_spec
plan <<<"$GOOD"
run "$ROOT"
expect_status 0 "complete table"
expect_line '5 ID\(s\) in spec.md, 6 row\(s\), 0 finding\(s\)' "summary counts"
expect_no_line 'AC-50|AC-51|REQ-003|REQ-900' "fence, comment and other sections define no ID"

# --- the four findings of the issue

plan <<<"$(grep -v 'NFR-2' <<<"$GOOD")"
run "$ROOT"
expect_status 3 "ID without a row"
expect_line '^missing +NFR-2 \(spec.md line 16\)' "missing names the ID and its line"

plan <<<"$GOOD
| spec.md REQ-010 | \"x\" | T1 | t |"
run "$ROOT"
expect_status 3 "row for an unknown ID"
expect_line '^unknown .*REQ-010' "unknown names the ID"

plan <<<"${GOOD/| T1, T2 |/| later plan |}"
run "$ROOT"
expect_status 3 "row without a task"
expect_line '^no-task .*REQ-002.*names no task' "no-task names the row"
expect_no_line '^missing' "a row without a task is not also missing"

plan <<<"${GOOD/| T1, T2 |/| |}"
run "$ROOT"
expect_line '^no-task .*REQ-002' "empty Tasks cell"

plan <<<"${GOOD/DEFERRED — lands in portal/DEFERRED —}"
run "$ROOT"
expect_status 3 "DEFERRED without a reason"
expect_line '^no-task .*AC-2.*without a reason' "deferral needs a reason"

plan <<<"${GOOD/| T1, T2 |/| T1, T9 |}"
run "$ROOT"
expect_status 3 "row for a task the plan does not have"
expect_line '^bad-task .*REQ-002.*no Task 9' "bad-task names the task"
expect_no_line 'no Task 1' "the existing task is accepted"

# --- cell forms

plan <<<"${GOOD/| T1, T2 |/| Tasks 1, 2 |}"
run "$ROOT"
expect_status 0 "bare task numbers"
plan <<<"${GOOD/| T1–T3 |/| T2–T5 |}"
run "$ROOT"
expect_line 'no Task 4' "a task range is expanded"

plan <<<"$(sed 's/REQ-001/REQ-1/; s/AC-1 /AC-01 /' <<<"$GOOD")"
run "$ROOT"
expect_status 0 "leading zeros do not matter"

plan <<<"$(grep -v 'REQ-002\|NFR' <<<"$GOOD" | sed 's/REQ-001/REQ-001, REQ-002, NFR-2/')"
run "$ROOT"
expect_status 0 "several IDs in one Source cell"

plan <<<"${GOOD/a \\| b/a | b}"
run "$ROOT"
expect_status 3 "unescaped pipe"
expect_line '^bad-row .*REQ-002' "bad-row names the row"
expect_no_line '^(missing|no-task)' "an unescaped pipe is one finding"

# --- a table without the Test column, and no table

plan <<<"$GOOD"
sed 's/ | Test |$/ |/; s/^|---|:---|---|---|$/|---|---|---|/; s/ | t |$/ |/; s/ | — |$/ |/' "$ROOT/implementation-plan.md" > "$ROOT/p" && mv "$ROOT/p" "$ROOT/implementation-plan.md"
run "$ROOT"
expect_status 0 "table without a Test column"

printf '### Task 1: x\n' > "$ROOT/implementation-plan.md"
run "$ROOT"
expect_status 3 "no table"
expect_line '^no-table' "no-table is reported"

# --- requirements without a prefix, criteria without an ID, CRLF

spec <<'MD'
## Requirements

1. The user must export.
   1. A nested note.
2. The file must be CSV.

## Acceptance Criteria

- [ ] A click downloads a file.
MD
plan <<<'| spec.md R1 | "a" | T1 | t |'
run "$ROOT"
expect_status 3 "unprefixed requirement without a row"
expect_line '^missing +R2 ' "unprefixed requirements are R<n>"
expect_line '^note: not checked: no ID, spec.md line 9$' "a criterion without an ID is named as unchecked"

base_spec
plan <<<"$GOOD"
for f in spec.md implementation-plan.md; do awk '{printf "%s\r\n", $0}' "$ROOT/$f" > "$ROOT/c" && mv "$ROOT/c" "$ROOT/$f"; done
run "$ROOT"
expect_status 0 "CRLF files"

# --- spec layouts (each one hid or invented a requirement in review)

# one ROW...: a plan that maps each given Source to Task 1.
one() { for s in "$@"; do printf '| %s | "x" | T1 | t |\n' "$s"; done | plan; }

spec <<'MD'
## Requirements

### REQ-001: Export

1. click
2. save

#### Acceptance Criteria

- [ ] AC-1: a

### REQ-002: Import

#### Acceptance Criteria

- [ ] AC-2: b
MD
one "spec.md REQ-001" "spec.md AC-1" "spec.md AC-2"
run "$ROOT"
expect_status 3 "criteria nested under each requirement"
expect_line '^missing +REQ-002' "the requirement after nested criteria is read"
expect_no_line 'R1|R2 |note:' "steps under a requirement heading are not requirements"

spec <<'MD'
## Functional Requirements

1. a
2. b

## Non-Functional Requirements

1. c
MD
one "spec.md R1" "spec.md R2"
run "$ROOT"
expect_line '^note: .*used twice.*R1 \(line 8\)' "restarted numbering is named as unchecked"

spec <<'MD'
## Requirements

1. REQ-001: strip `<!--` markers
2. REQ-002: b
```js x``` starts this line
3. REQ-003: c
MD
one "spec.md REQ-001"
run "$ROOT"
expect_line '^missing +REQ-002' "a comment opener in inline code hides nothing"
expect_line '^missing +REQ-003' "an inline span in triple backticks hides nothing"

printf '## Requirements\n\n1. REQ-001: a\n\n<!-- open\n\n2. REQ-002: b\n' > "$ROOT/spec.md"
run "$ROOT"
expect_status 3 "a comment that never closes is not a pass"
expect_line '^unread .*spec.md: the comment on line 5' "unread names the line"
printf '## Requirements\n\n1. REQ-001: a\n\n```\n\n2. REQ-002: b\n' > "$ROOT/spec.md"
run "$ROOT"
expect_line '^unread .*spec.md: the code fence on line 5' "a fence that never closes is reported"

spec <<'MD'
## Requirements

- REQ-001: a
- NFR-1 At most 50 rows
- UTF-8 encoding is used
- SHA-256 checksums

## Constraints

- NFR-2: b

## User Stories

- US-1: As a clerk, I want an export.

## Out of Scope

- REQ-003: PDF export

## Open Questions

### Resolved requirement questions

1. Which format? CSV.

### Requirements

1. REQ-008: maybe
MD
one "spec.md REQ-001" "spec.md NFR-1" "spec.md NFR-2" "spec.md US-1"
run "$ROOT"
expect_status 0 "technical names, other sections and questions need no row"
expect_line '^note: not checked: no ID, spec.md line 5, 6$' "items without an ID are named"
one "spec.md REQ-001" "spec.md NFR-1"
run "$ROOT"
expect_line '^missing +NFR-2' "a known prefix counts outside the requirement sections"
one "spec.md REQ-001" "spec.md NFR-1" "spec.md NFR-2" "spec.md REQ-003"
run "$ROOT"
expect_status 3 "a row for a requirement moved out of scope"
expect_line '^unknown .*REQ-003' "a dropped requirement loses its row"

# --- Source and Tasks cells

printf '## Requirements\n\n1. REQ-001: a\n2. REQ-002: b\n' > "$ROOT/spec.md"
one "spec.md REQ-001; tech-spec.md step 3" "REQ-002 (tech-spec step 4)"
run "$ROOT"
expect_status 0 "a row that cites both documents"
one "spec.md REQ-001" "tech-spec.md step 1 (REQ-002)"
run "$ROOT"
expect_line '^missing +REQ-002' "a tech-spec row does not cover the requirement it names"

# tasks CELL: one row with this Tasks cell.
tasks() { printf '| REQ-001, REQ-002 | "x" | %s | t |\n' "$1" | plan; run "$ROOT"; }
for cell in 'Tasks 1 and 2' 'Tasks 1 & 2' 'Tasks 1-3' 'T1-3' '1, 2' '1 2' '**T1**, T2' 'T1, T2, and T3' 'T3 (2 retries, 9 cases)' 'T3 — 9 cases'; do
  tasks "$cell"
  expect_status 0 "Tasks cell '$cell'"
done
for cell in 'Task 1 and 9' 'Tasks 1 and 9' 'T1, 9' 'Tasks 7-9' 'T1; T9'; do
  tasks "$cell"
  expect_line '^bad-task .*no Task 9' "Tasks cell '$cell'"
done

# --- two tables in the section

{
  printf '### Task 1: x\n\n## Spec Coverage\n\n### Requirements\n\n| Source | Requirement | Tasks | Test |\n|---|---|---|---|\n| REQ-001 | "a" | T1 | t |\n\n| REQ-002 | "b" | T1 | t |\n'
  printf '\n### Steps\n\n| Source | Tasks |\n|---|---|\n| tech-spec.md step 1 | T1 |\n'
} > "$ROOT/implementation-plan.md"
run "$ROOT"
expect_status 0 "each table in the section has its own header"
expect_line ' 3 row\(s\)' "rows after a blank line still count"

# --- errors

run
expect_status 2 "no argument"
run "$ROOT/none"
expect_status 2 "missing folder"
printf '## Overview\n\nText.\n' > "$ROOT/spec.md"
run "$ROOT"
expect_status 2 "a spec without IDs is not a pass"

# --- the plans of the eval fixtures

mkdir "$ROOT/real"
cp "$EVALS/_fixtures/project-due-dates/.ai/features/invoice-due-dates/spec.md" "$ROOT/real/"
for p in _fixtures/due-dates-mid-plan feature-implement-dispatch/workspace/.ai/features/invoice-due-dates; do
  cp "$EVALS/$p/implementation-plan.md" "$ROOT/real/"
  run "$ROOT/real"
  expect_status 0 "fixture plan $p"
  expect_line '8 ID\(s\) in spec.md, 10 row\(s\)' "fixture plan $p: counts"
done

echo "spec-coverage: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
