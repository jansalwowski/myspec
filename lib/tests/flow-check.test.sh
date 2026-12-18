#!/usr/bin/env bash
# Tests for lib/flow-check.mjs: the deterministic check of a feature's flow
# model (flow.yml, format in skills/feature-spec/references/flow.md). Each
# finding carries a rule id, a path from start and a fix.
#
# Usage: flow-check.test.sh [path-to-script]

set -uo pipefail

HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
SCRIPT="${1:-$HERE/../flow-check.mjs}"
FORMAT="$HERE/../../skills/feature-spec/references/flow.md"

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

expect_status() {   # expect_status <code> <description>
  if [ "$STATUS" = "$1" ]; then ok; else fail "$2 (exit $STATUS, want $1; output: $OUTPUT)"; fi
}
expect_line() {     # expect_line <regex> <description>
  if grep -Eq -- "$1" <<<"$OUTPUT"; then ok; else fail "$2 (no line matching: $1; output: $OUTPUT)"; fi
}
expect_no_line() {  # expect_no_line <regex> <description>
  if grep -Eq -- "$1" <<<"$OUTPUT"; then fail "$2 (unexpected line matching: $1)"; else ok; fi
}

# check: run the script on stdin written to a file.
check() { cat > "$ROOT/flow.yml"; OUTPUT=$(node "$SCRIPT" "$ROOT/flow.yml" 2>&1); STATUS=$?; }

# A small valid flow; tests add or swap lines.
HEAD='_meta: { feature: t, version: 1, created: "2026-12-17" }
start: a'

# --- the format's own example is clean ---
check < <(awk '/^```yaml/{f=1;next} /^```/{if(f)exit} f' "$FORMAT")
expect_status 0 "flow.md example: no findings"
expect_line '^flow-check: no findings$' "flow.md example: says so"

# --- the issue's repro: a dead-end error step, review uses a branch-only field ---
check <<EOF
$HEAD
fields:
  - { id: kind, why: "Pick the branch" }
  - { id: budget, why: "Size the grant" }
steps:
  - { id: a, type: step, title: A, collects: [kind] }
  - { id: equipment, type: step, title: E, collects: [budget] }
  - { id: travel, type: step, title: T }
  - { id: review, type: review, title: R, uses: [kind, budget] }
  - { id: error, type: step, title: Error }
  - { id: done, type: end, outcome: success, title: Done }
  - { id: stop, type: end, outcome: stopped, title: Stop }
transitions:
  - { from: a, event: continue, guard: "equipment", to: equipment }
  - { from: a, event: continue, guard: else, to: travel }
  - { from: a, event: cancel, to: stop }
  - { from: equipment, event: continue, to: review }
  - { from: equipment, event: back, to: a }
  - { from: travel, event: continue, to: review }
  - { from: travel, event: back, to: a }
  - { from: review, event: submit, to: done, submits: [kind, budget] }
  - { from: review, event: submit-failed, to: error }
  - { from: review, event: back, to: a }
  - { from: review, event: change, to: a, returns: review }
  - { from: review, event: change, to: equipment, returns: review }
EOF
expect_status 3 "repro: findings exit 3"
expect_line '^R2 error: no end step is reachable' "repro: dead-end error step is R2"
expect_line '^  path: a → review → error$|^  path: a → equipment → review → error$|^  path: a → travel → review → error$' "repro: R2 shows a path to the dead end"
expect_line '^R3 error: no forward transition' "repro: dead-end error step has no forward transition"
expect_line '^R14 review: uses "budget"' "repro: review uses budget not collected on every path"
expect_line '^  path: a → travel → review$' "repro: R14 path goes through the branch that skips budget"
expect_line '^flow-check: 4 finding\(s\)$' "repro: budget on review is reported once, not again for submit"
expect_no_line 'R14 review: uses "kind"' "repro: kind is collected on every path"

# --- R0 references ---
check <<EOF
$HEAD
fields:
  - { id: x }
steps:
  - { id: a, type: step, title: A, collects: [x, y] }
  - { id: done, type: end, title: Done }
transitions:
  - { from: a, event: continue, to: nowhere }
  - { from: a, event: cancel, to: done }
EOF
expect_line '^R0 a: transition a --continue--> nowhere: "nowhere" is not a step' "R0: unknown target"
expect_line '^R0 a: "y" is not in fields' "R0: undeclared field"
expect_line '^R0 x: field "x" has no why' "R0: field without why"
expect_line '^R0 done: end step has no outcome' "R0: end without outcome"

check <<EOF
_meta: { feature: t }
start: missing
fields: []
steps:
  - { id: done, type: end, outcome: success, title: Done }
EOF
expect_status 3 "R0: start not a step exits 3"
expect_line '^R0 missing: start "missing" is not a step' "R0: start not a step"

# --- R1 unreachable, R4 end with transitions out ---
check <<EOF
$HEAD
fields: []
steps:
  - { id: a, type: step, title: A }
  - { id: orphan, type: step, title: O }
  - { id: done, type: end, outcome: success, title: Done }
transitions:
  - { from: a, event: continue, to: done }
  - { from: a, event: cancel, to: done }
  - { from: orphan, event: continue, to: done }
  - { from: orphan, event: back, to: a }
  - { from: done, event: continue, to: a }
EOF
expect_line '^R1 orphan: not reachable from start' "R1: orphan step"
expect_line '^R4 done: end step has transitions out' "R4: end with a transition out"

# --- R8 loop with no exit, R3 Back/Out ---
check <<EOF
$HEAD
fields: []
steps:
  - { id: a, type: step, title: A }
  - { id: fix, type: step, title: Fix }
  - { id: check, type: step, title: Check }
  - { id: done, type: end, outcome: success, title: Done }
transitions:
  - { from: a, event: continue, to: fix }
  - { from: a, event: skip, to: done }
  - { from: fix, event: continue, to: check }
  - { from: check, event: rejected, to: fix }
EOF
expect_line '^R8 fix: in a loop with no way out' "R8: fix and check loop forever"
expect_line '^R8 check: in a loop with no way out' "R8: both loop steps reported"
expect_line '^  path: a → fix$' "R8: path into the loop"
expect_line '^R3 a: start step has no Out event' "R3: start without Out"
expect_line '^R3 fix: no Back or Out event' "R3: step without Back or Out"

# --- a wait step needs no forward transition of its own, but R2 still holds ---
check <<EOF
$HEAD
fields: []
steps:
  - { id: a, type: step, title: A }
  - { id: w, type: wait, actor: approver, title: W }
  - { id: done, type: end, outcome: success, title: Done }
transitions:
  - { from: a, event: submit, to: w, once: true }
  - { from: a, event: cancel, to: done }
  - { from: w, event: withdraw, to: done }
EOF
expect_status 0 "wait: exempt from forward and Back/Out rules"

# --- R7 guards ---
check <<EOF
$HEAD
fields: []
steps:
  - { id: a, type: step, title: A }
  - { id: b, type: step, title: B }
  - { id: done, type: end, outcome: success, title: Done }
transitions:
  - { from: a, event: continue, guard: "x", to: b }
  - { from: a, event: continue, guard: "y", to: done }
  - { from: a, event: cancel, to: done }
  - { from: b, event: continue, guard: "z", to: done }
  - { from: b, event: continue, to: a }
  - { from: b, event: back, to: a }
EOF
expect_line '^R7 a: guarded "continue" has no guard: else' "R7: no else"
expect_line '^R7 b: "continue" mixes guarded and unguarded' "R7: guarded and unguarded mixed"

# --- R9 failure transitions, R15 twice, R16 unused, R18 review ---
check <<EOF
$HEAD
fields:
  - { id: email, why: W }
  - { id: phone, why: W }
  - { id: ghost, why: W }
steps:
  - { id: a, type: step, title: A, collects: [email, phone] }
  - { id: b, type: step, title: B, collects: [email] }
  - { id: review, type: review, title: R }
  - { id: done, type: end, outcome: success, title: Done }
transitions:
  - { from: a, event: continue, to: b, loads: true }
  - { from: a, event: cancel, to: done }
  - { from: b, event: continue, to: review }
  - { from: b, event: back, to: a }
  - { from: review, event: submit, to: done, submits: [email] }
  - { from: review, event: back, to: b }
EOF
expect_line '^R9 a: "continue" loads data but has no "continue-failed"' "R9: load without failure"
expect_line '^R9 review: "submit" submits but has no "submit-failed"' "R9: submit without failure"
expect_line '^R15 b: collects "email" again \(first on "a"\)' "R15: email twice on one path"
expect_line '^  path: a → b$' "R15: path through both steps"
expect_line '^R16 a: collects "phone", but no step from here on' "R16: phone never used"
expect_line '^R16 ghost: field "ghost" is declared but no step collects it' "R16: declared, never collected"
expect_line '^R18 review: submits "email" but does not show it' "R18: review does not show a submitted field"
expect_line '^R18 review: has no change transition to "a", which collects "email"' "R18: review cannot change a submitted field"
expect_line '^R18 review: has no change transition to "b", which collects "email"' "R18: one finding per collecting step"
expect_no_line '^R16 a: collects "email"' "R16: submitted field counts as used"

# --- a retry loop on the same step is not a second collection ---
check <<EOF
$HEAD
fields:
  - { id: code, why: W }
steps:
  - { id: a, type: step, title: A, collects: [code] }
  - { id: verify, type: wait, title: V }
  - { id: done, type: end, outcome: success, title: Done }
transitions:
  - { from: a, event: submit, to: verify, submits: [code] }
  - { from: a, event: submit-failed, to: a }
  - { from: a, event: cancel, to: done }
  - { from: verify, event: rejected, to: a }
  - { from: verify, event: accepted, to: done }
EOF
expect_status 0 "retry loop: same step collecting again is fine"

# --- block-style items and flow values over several lines parse ---
check <<EOF
# a comment
$HEAD
fields:
- id: name   # trailing comment
  why: "Greet the user, # not a comment"
steps:
  - id: a
    type: step
    title: 'It''s A'
    collects: [name]
  - { id: done, type: end, outcome: success,
      title: Done, uses: [name] }
transitions:
  - { from: a, event: continue, to: done }
  - { from: a, event: cancel, to: done }
EOF
expect_status 0 "parser: block items, comments, quotes, multi-line flow"

# --- R18 needs a change to each collecting step, one per branch ---
check <<EOF
$HEAD
fields:
  - { id: budget, why: W }
steps:
  - { id: a, type: step, title: A }
  - { id: eq, type: step, title: E, collects: [budget] }
  - { id: tr, type: step, title: T, collects: [budget] }
  - { id: review, type: review, title: R, uses: [budget] }
  - { id: done, type: end, outcome: success, title: Done }
transitions:
  - { from: a, event: continue, guard: "equipment", to: eq }
  - { from: a, event: continue, guard: else, to: tr }
  - { from: a, event: cancel, to: done }
  - { from: eq, event: continue, to: review }
  - { from: eq, event: back, to: a }
  - { from: tr, event: continue, to: review }
  - { from: tr, event: back, to: a }
  - { from: review, event: submit, to: done, submits: [budget] }
  - { from: review, event: submit-failed, to: review }
  - { from: review, event: change, to: eq, returns: review }
EOF
expect_line '^R18 review: has no change transition to "tr", which collects "budget"' "R18: the travel branch cannot change budget"
expect_no_line 'to "eq", which collects' "R18: eq has its change"
expect_no_line 'does not return to' "R18: a change with returns: review returns"

check <<EOF
$HEAD
fields:
  - { id: budget, why: W }
steps:
  - { id: a, type: step, title: A, collects: [budget] }
  - { id: review, type: review, title: R, uses: [budget] }
  - { id: done, type: end, outcome: success, title: Done }
transitions:
  - { from: a, event: continue, to: review }
  - { from: a, event: cancel, to: done }
  - { from: review, event: back, to: a }
  - { from: review, event: change, to: a }
  - { from: review, event: submit, to: done, submits: [budget] }
  - { from: review, event: submit-failed, to: review }
EOF
expect_line '^R18 review: the change to "a" does not return to "review"' "R18: a change from review without returns"
expect_no_line 'has no change transition' "R18: the change itself is there"

# --- a field read in a guard on the step that collects it ---
check <<EOF
$HEAD
fields:
  - { id: age, why: "Decide eligibility" }
steps:
  - { id: a, type: step, title: A, collects: [age], uses: [age] }
  - { id: b, type: step, title: B }
  - { id: no, type: end, outcome: stopped, title: No }
  - { id: done, type: end, outcome: success, title: Done }
transitions:
  - { from: a, event: continue, guard: "age under 18", to: no }
  - { from: a, event: continue, guard: else, to: b }
  - { from: a, event: cancel, to: no }
  - { from: b, event: continue, to: done }
  - { from: b, event: back, to: a }
EOF
expect_status 0 "guard field: its own step collects it, so neither R14 nor R16"

# --- a step reached only by once: true needs no Back or Out ---
check <<EOF
$HEAD
fields: []
steps:
  - { id: a, type: step, title: A }
  - { id: thanks, type: step, title: Thanks }
  - { id: done, type: end, outcome: success, title: Done }
transitions:
  - { from: a, event: pay, to: thanks, once: true }
  - { from: a, event: cancel, to: done }
  - { from: thanks, event: continue, to: done }
EOF
expect_status 0 "once: the step after a one-time action needs no Back or Out"

# --- R7: else must be the single last guard ---
check <<EOF
$HEAD
fields: []
steps:
  - { id: a, type: step, title: A }
  - { id: b, type: step, title: B }
  - { id: done, type: end, outcome: success, title: Done }
transitions:
  - { from: a, event: continue, guard: else, to: b }
  - { from: a, event: continue, guard: "x", to: done }
  - { from: a, event: cancel, to: done }
  - { from: b, event: continue, guard: "y", to: done }
  - { from: b, event: continue, guard: else, to: done }
  - { from: b, event: continue, guard: else, to: a }
  - { from: b, event: back, to: a }
EOF
expect_line '^R7 a: guarded "continue" must end with one guard: else' "R7: else first"
expect_line '^R7 b: guarded "continue" must end with one guard: else' "R7: two else"

# --- data rules walk forward events only ---
check <<EOF
$HEAD
fields:
  - { id: reason, why: W }
steps:
  - { id: a, type: step, title: A }
  - { id: oops, type: step, title: Oops, collects: [reason] }
  - { id: review, type: review, title: R, uses: [reason] }
  - { id: done, type: end, outcome: success, title: Done }
transitions:
  - { from: a, event: continue, to: review }
  - { from: a, event: cancel, to: done }
  - { from: a, event: continue-failed, to: oops }
  - { from: oops, event: continue, to: review }
  - { from: oops, event: back, to: a }
  - { from: review, event: submit, to: done, submits: [reason] }
  - { from: review, event: submit-failed, to: review }
  - { from: review, event: back, to: a }
  - { from: review, event: change, to: oops, returns: review }
EOF
expect_line '^R14 review: uses "reason"' "forward only: a field collected after a -failed edge is not on the path"
expect_line '^  path: a → review$' "forward only: the path skips the failure step"

# A -failed edge that skips the collecting step is not a path: still clean.
check <<EOF
$HEAD
fields:
  - { id: reason, why: W }
steps:
  - { id: a, type: step, title: A }
  - { id: b, type: step, title: B, collects: [reason] }
  - { id: review, type: review, title: R, uses: [reason] }
  - { id: done, type: end, outcome: success, title: Done }
transitions:
  - { from: a, event: continue, to: b }
  - { from: a, event: cancel, to: done }
  - { from: a, event: continue-failed, to: review }
  - { from: b, event: continue, to: review }
  - { from: b, event: back, to: a }
  - { from: review, event: submit, to: done, submits: [reason] }
  - { from: review, event: submit-failed, to: review }
  - { from: review, event: back, to: b }
  - { from: review, event: change, to: b, returns: review }
EOF
expect_status 0 "forward only: a -failed edge around the collecting step is no path"

# --- R14 on submits alone ---
check <<EOF
$HEAD
fields:
  - { id: note, why: W }
steps:
  - { id: a, type: step, title: A }
  - { id: n, type: step, title: N, collects: [note] }
  - { id: done, type: end, outcome: success, title: Done }
transitions:
  - { from: a, event: submit, to: done, submits: [note] }
  - { from: a, event: submit-failed, to: a }
  - { from: a, event: cancel, to: done }
  - { from: a, event: add-note, to: n }
  - { from: n, event: continue, to: a }
  - { from: n, event: back, to: a }
EOF
expect_line '^R14 a: --submit--> submits "note"' "R14: a submitted field not collected before"

# --- parser: apostrophes, colons, escapes, numbers, CRLF ---
parsed() { node --input-type=module -e "import { parseYaml } from '$SCRIPT'; process.stdout.write(JSON.stringify(parseYaml(process.argv[1])))" -- "$1"; }
OUTPUT=$(parsed $'- id: a\n  title: You can\'t apply # note')
expect_line '"title":"You can.t apply"\}' "parser: apostrophe in a plain value, comment still stripped"
OUTPUT=$(parsed $'- { id: a, title: You can\'t apply }\n- { id: b }')
expect_line '^\[\{"id":"a","title":"You can.t apply"\},\{"id":"b"\}\]$' "parser: apostrophe inside a flow mapping"
OUTPUT=$(parsed $'why: see https://x.example\nat: Starts at 10:30\nf: { u: http://a.b/c }')
expect_line '"why":"see https://x.example"' "parser: URL in a plain value"
expect_line '"at":"Starts at 10:30"' "parser: time in a plain value"
expect_line '"u":"http://a.b/c"' "parser: URL in a flow mapping"
OUTPUT=$(parsed 'a: "x\ny \u00e9\t\"q\""')
expect_line '^\{"a":"x\\ny é\\t\\"q\\""\}$' "parser: double-quoted escapes decoded"
OUTPUT=$(parsed $'a: 1\r\nb: [x, y]\r\n')
expect_line '^\{"a":1,"b":\["x","y"\]\}$' "parser: CRLF line ends"

check <<EOF
_meta: { feature: t }
start: 1
fields: []
steps:
  - { id: 1, type: step, title: One }
  - { id: 2, type: end, outcome: success, title: Two }
transitions:
  - { from: 1, event: continue, to: 2 }
  - { from: 1, event: cancel, to: 2 }
EOF
expect_status 0 "numeric ids are read as ids"

# --- errors exit 2 ---
check <<EOF
$HEAD
fields:
  - { id: x, why: W }
  - { id: x, why: W }
steps:
  - { id: a, type: step, title: A, collects: { x: 1 } }
EOF
expect_status 2 "shape: duplicate field and non-list collects exit 2"
expect_line 'field "x" is declared twice' "shape: duplicate field named"
expect_line 'step "a" collects is not a list of ids' "shape: non-list collects named"

check <<EOF
$HEAD
steps:
  - { id: a, id: b, type: step, title: A }
EOF
expect_status 2 "parse: duplicate key in a flow mapping exits 2"
expect_line 'duplicate key "id"' "parse: duplicate flow key named"

check <<EOF
$HEAD
steps:
  - { id: a, type: step, title: A
transitions: []
EOF
expect_status 2 "parse: unclosed flow mapping exits 2"
expect_line 'line [0-9]+:' "parse: error names a line"

check <<EOF
$HEAD
steps: []
EOF
expect_status 2 "shape: no steps exits 2"
expect_line '"steps" is missing or empty' "shape: says why"

check <<EOF
$HEAD
steps:
  - { id: a, type: screen, title: A }
  - { type: step, title: B }
EOF
expect_status 2 "shape: bad type and missing id exit 2"
expect_line 'step "a" has type "screen"' "shape: bad type named"
expect_line 'steps\[1\] has no id' "shape: missing id named"

OUTPUT=$(node "$SCRIPT" 2>&1); STATUS=$?
expect_status 2 "usage: no argument exits 2"
OUTPUT=$(node "$SCRIPT" "$ROOT/none.yml" 2>&1); STATUS=$?
expect_status 2 "usage: missing file exits 2"

# --- --mockups: screens against the flow.md example ---
FLOW="$ROOT/example.yml"
awk '/^```yaml/{f=1;next} /^```/{if(f)exit} f' "$FORMAT" > "$FLOW"
M="$ROOT/mockups"
mockups() { OUTPUT=$(node "$SCRIPT" "$FLOW" --mockups "$M" 2>&1); STATUS=$?; }
clean_set() {
  rm -rf "$M"; mkdir -p "$M"
  printf '%s\n' '<!-- title: Eligibility -->' '<a data-flow="continue" href="#contact">Continue</a>' '<a data-flow="cancel" href="#cancelled">Cancel</a>' > "$M/Eligibility.html"
  printf '%s\n' '<p>Age 34</p>' '<a data-flow="back" href="#eligibility">Back</a>' '<a href="#review" class="btn" data-flow="continue">Continue</a>' > "$M/contact.html"
  printf '%s\n' '<dl><dt>Age</dt><dd>34</dd><dt>Email</dt><dd>ana@example.com</dd></dl>' \
    '<a data-flow="change" href="#eligibility">Change age</a>' '<a data-flow="change" href="#contact">Change email</a>' \
    "<a data-flow='back' href='#contact'>Back</a>" '<a data-flow="submit" href="#approval">Send</a>' > "$M/review.html"
  printf '%s\n' '<p>Waiting</p>' '<a data-flow="withdraw" href="#cancelled">Withdraw</a>' > "$M/approval.html"
  for s in 'done' not-eligible cancelled; do printf '<h1>%s</h1>\n' "$s" > "$M/$s.html"; done
  printf '%s\n' '# notes' > "$M/README.md"
  cat > "$M/flow-fixture.json" <<'JSON'
{ "_meta": { "feature": "t", "created": "2026-12-18" },
  "values": { "age": 34, "email": "ana@example.com" },
  "paths": [
    { "id": "approved", "persona": "Ana, 34", "steps": ["eligibility", "contact", "review", "approval", "done"] },
    { "id": "too-young", "persona": "Tom, 16", "steps": ["eligibility", "not-eligible"] } ] }
JSON
}

clean_set; mockups
expect_status 0 "mockups: clean set has no findings"

clean_set; rm "$M/contact.html"; mockups
expect_status 3 "mockups: missing file exits 3"
expect_line '^R5 contact: no mockup file for this step' "R5: step without a file"

clean_set; cp "$M/contact.html" "$M/Contact.vue"; mockups
expect_line '^R5 contact: two mockup files for step "contact"' "R5: two files for one step"

clean_set; sed -i.bak '/withdraw/d' "$M/approval.html"; sed -i.bak '/submit/d' "$M/review.html"; mockups
expect_line '^R5 approval: approval.html has no control for "withdraw"' "R5: wait step Out event needs a control"
expect_line '^R5 review: review.html has no control for "submit"' "R5: missing submit control"
expect_no_line 'no control for "approved"' "R5: another actor's event is no control"
expect_no_line 'no control for "submit-failed"' "R5: failure is no control"

clean_set; printf '%s\n' '<a data-flow="save-exit" href="#cancelled">Save</a>' '<a data-flow="back" href="#review">Back</a>' >> "$M/contact.html"; mockups
expect_line '^R5 contact: contact.html has a control for "save-exit", which "contact" has no transition for' "R5: dead control"
expect_line '^R5 contact: contact.html: the "back" control links to #review; flow.yml sends it to eligibility' "R5: wrong href"

clean_set; sed -i.bak 's/ana@example.com/ana@example.org/' "$M/review.html"; mockups
expect_line '^R21 review: review.html does not show "email" as "ana@example.com"' "R21: review shows other sample data"
expect_no_line '^R21 review: .*"age"' "R21: a number value matches its text"

clean_set; printf '%s\n' '{ "values": { "age": 34 }, "paths": [ { "id": "p", "steps": ["eligibility", "contact", "approval", "done"] } ] }' > "$M/flow-fixture.json"; mockups
expect_line '^R0 contact: flow-fixture.json has no value for "email"|^R0 review: flow-fixture.json has no value for "email"' "R0: fixture misses a used field"
expect_line '^R22 p: no forward transition contact → approval' "R22: path is not a walk"
expect_line '^R22 eligibility: no fixture path takes eligibility --continue \[age under 18\]--> not-eligible' "R22: branch with no path"

clean_set; printf '%s\n' '{ "values": { "age": 34, "email": "ana@example.com" }, "paths": [ { "id": "p", "steps": ["contact", "review"] } ] }' > "$M/flow-fixture.json"; mockups
expect_line '^R22 p: path does not begin at start "eligibility"' "R22: path not from start"
expect_line '^R22 p: path does not finish on an end step' "R22: path not to an end"

clean_set; rm "$M/flow-fixture.json"; mockups
expect_line '^R0 flow-fixture.json: no flow-fixture.json in the mockups folder' "R0: no fixture"

clean_set; printf '{ bad' > "$M/flow-fixture.json"; mockups
expect_status 2 "mockups: unreadable fixture exits 2"
OUTPUT=$(node "$SCRIPT" "$FLOW" --mockups 2>&1); STATUS=$?
expect_status 2 "usage: --mockups without a folder exits 2"
OUTPUT=$(node "$SCRIPT" "$FLOW" --mockups "$ROOT/no-such-dir" 2>&1); STATUS=$?
expect_status 2 "usage: --mockups folder that does not exist exits 2"

# R5 is per transition: each target of an unguarded event has its own control.
clean_set; sed -i.bak '/Change age/d' "$M/review.html"; mockups
expect_line '^R5 review: review.html has no control for "change" to #eligibility' "R5: change control to each collecting step"
expect_no_line 'no control for "change" to #contact' "R5: the other change control counts"

clean_set; sed -i.bak 's|<a data-flow="continue" href="#contact">|<a data-flow="continue">|' "$M/Eligibility.html"; mockups
expect_no_line '^R5 eligibility' "R5: a guarded group needs one control, href optional"

clean_set; printf '%s\n' '<!-- title: Contact -->' '<p>Age 34</p>' '<a onClick={() => track()} data-flow="back" onMouseOver={() => hint()} href="#eligibility">Back</a>' \
  '<a data-href="#x" href="#review" data-flow="continue">Continue</a>' > "$M/contact.html"; mockups
expect_status 0 "R5: '=>' inside a tag and data-href before href are read right"

clean_set; sed -i.bak "s|<a href=\"#review\" class=\"btn\" data-flow=\"continue\">|<a :href=\"'#review'\" data-flow=\"continue\">|" "$M/contact.html"; mockups
expect_line '^R5 contact: contact.html has no control for "continue" to #review' "R5: a bound href is not a link"

clean_set; mv "$M/not-eligible.html" "$M/NotEligible.vue"; mockups
expect_status 0 "R5: file names ignore case and dashes"

# R21 matches whole values, after HTML entities are decoded.
clean_set; sed -i.bak 's|<dd>34</dd>|<dd>Year 2034</dd>|' "$M/review.html"; sed -i.bak 's|Age 34|Age 2034|' "$M/contact.html"; mockups
expect_line '^R21 review: review.html does not show "age" as "34"' "R21: a value inside a longer number does not count"

clean_set; sed -i.bak 's|ana@example.com|o\&#39;brien@example.com|' "$M/review.html"; sed -i.bak 's|"ana@example.com"|"o'"'"'brien@example.com"|' "$M/flow-fixture.json"; mockups
expect_no_line '^R21' "R21: HTML entities are decoded before matching"

clean_set; sed -i.bak 's|"age": 34|"age": ""|; s|"email": "ana@example.com"|"email": { "a": 1 }|' "$M/flow-fixture.json"; mockups
expect_line '^R0 contact: flow-fixture.json has no text value for "age"' "R0: empty value"
expect_line '^R0 review: flow-fixture.json has no text value for "email"' "R0: object value"
expect_no_line 'object Object' "R0: object value is not printed as text"

clean_set; printf '%s\n' '{ "values": [], "paths": {} }' > "$M/flow-fixture.json"; mockups
expect_line '^R0 flow-fixture.json: "values" is not an object' "R0: values of the wrong type"
expect_line '^R0 flow-fixture.json: "paths" is not a list' "R0: paths of the wrong type"

clean_set; printf '%s\n' '{ "values": { "age": 34, "email": "ana@example.com" }, "paths": [ { "id": "e", "steps": [] }, { "id": "u", "steps": ["eligibility", "ghost", "done"] } ] }' > "$M/flow-fixture.json"; mockups
expect_line '^R22 e: path does not begin at start' "R22: empty path"
expect_line '^R22 u: no forward transition eligibility → ghost' "R22: unknown step in a path"

# R22 asks only for forward transitions a forward walk can reach; timeout is no control.
FLOW_MAIN="$FLOW"; FLOW="$ROOT/expiry.yml"
awk '/^```yaml/{f=1;next} /^```/{if(f)exit} f' "$FORMAT" | awk '
  /^steps:/ { print; print "  - { id: expired, type: step, title: \"Session expired\" }"; next }
  /^open-questions:/ { print "  - { from: review, event: timeout, to: expired }"; print "  - { from: expired, event: resume, to: review }"; print "  - { from: expired, event: cancel, to: cancelled }" }
  { print }' > "$FLOW"
clean_set; printf '%s\n' '<a data-flow="resume" href="#review">Resume</a>' '<a data-flow="cancel" href="#cancelled">Cancel</a>' > "$M/expired.html"; mockups
expect_status 0 "R22: a step reached only by an Out event needs no fixture path; timeout needs no control"
FLOW="$FLOW_MAIN"

printf '%d passed / %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
