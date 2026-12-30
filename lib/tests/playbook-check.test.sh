#!/usr/bin/env bash
# Tests for lib/playbook-check.mjs: the deterministic check of a playbook
# (format in skills/playbook/references/format.md). Each finding carries a
# rule id and a fix; --mermaid and --json print the graph.
#
# Usage: playbook-check.test.sh [path-to-script]

set -uo pipefail

HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
SCRIPT="${1:-$HERE/../playbook-check.mjs}"
PLUGIN=$(cd "$HERE/../.." && pwd)
FORMAT="$PLUGIN/skills/playbook/references/format.md"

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

# check <name> [flag]: stdin is the playbook, written to <name>.md.
check() { cat > "$ROOT/$1.md"; OUTPUT=$(node "$SCRIPT" "$ROOT/$1.md" ${2:+"$2"} 2>&1); STATUS=$?; }

# A minimal valid playbook body; tests add nodes and edges around it.
pb() {  # pb <name> <nodes> <edges>
  printf -- '---\nname: %s\ndescription: test\nstart: a\nnodes:\n%s\nedges:\n%s\n---\nBody text.\n' "$1" "$2" "$3"
}

# --- the format's own example is clean, and every shipped playbook too ---
awk '/^```yaml/{f=1;next} /^```/{if(f)exit} f' "$FORMAT" > "$ROOT/mockup-first.md"
OUTPUT=$(node "$SCRIPT" "$ROOT/mockup-first.md" 2>&1); STATUS=$?
expect_status 0 "format.md example: no findings"
expect_line '^playbook-check: no findings$' "format.md example: says so"
awk '/^```yaml/{f=1;next} /^```/{if(f)exit} f' "$PLUGIN/website/playbooks.md" > "$ROOT/fix-and-pr.md"
OUTPUT=$(node "$SCRIPT" "$ROOT/fix-and-pr.md" 2>&1); STATUS=$?
expect_status 0 "website/playbooks.md example: no findings"
for f in "$PLUGIN"/playbooks/*.md; do
  [ -f "$f" ] || continue
  OUTPUT=$(node "$SCRIPT" "$f" 2>&1); STATUS=$?
  expect_status 0 "shipped $(basename "$f"): no findings"
done

# --- mermaid and json ---
OUTPUT=$(node "$SCRIPT" "$ROOT/mockup-first.md" --mermaid 2>&1); STATUS=$?
expect_status 0 "mermaid: exit 0"
expect_line '^flowchart TD$' "mermaid: flowchart header"
expect_line '^  n_mockups_ok\{"Are the mockups good enough to build from\?"\}$' "mermaid: gate is a rhombus, dashes in ids become _"
expect_line '^  n_demo_ok -->\|"fix"\| n_fixes$' "mermaid: gate edge carries its option"
expect_line '^  n_fixes -->\|"max 3"\| n_demo$' "mermaid: loop edge carries max"
expect_line '^  n_done\(\["Merged"\]\)$' "mermaid: end node is a stadium"
expect_line 'autopilot</small>' "mermaid: autopilot chain is marked"
OUTPUT=$(node "$SCRIPT" "$ROOT/mockup-first.md" --json 2>&1); STATUS=$?
expect_status 0 "json: exit 0"
if node -e 'const m=JSON.parse(process.argv[1]); if (m.start!=="requirements"||m.nodes.length!==10||m.edges.length!==11||m.nodes[2].options.join()!=="yes,no"||!m.body.startsWith("Pick this")) process.exit(1)' "$OUTPUT"; then ok; else fail "json: model shape (output: $OUTPUT)"; fi

# --- usage and parse errors exit 2 ---
OUTPUT=$(node "$SCRIPT" 2>&1); STATUS=$?
expect_status 2 "no argument: usage"
OUTPUT=$(node "$SCRIPT" "$ROOT/missing.md" 2>&1); STATUS=$?
expect_status 2 "missing file: exit 2"
check nofront < <(printf 'name: x\n')
expect_status 2 "no frontmatter: exit 2"
expect_line 'no YAML frontmatter' "no frontmatter: says so"
check badyaml < <(printf -- '---\nname: [x\n---\n')
expect_status 2 "bad YAML: exit 2"

# --- P0 shape ---
check p0name < <(pb other '  - { id: a, skill: code-review }
  - { id: z, end: done }' '  - { from: a, to: z }')
expect_status 3 "name mismatch: findings"
expect_line '^P0 file: name "other" does not match the file name p0name.md' "name mismatch: P0"
check My_Flow < <(pb My_Flow '  - { id: a, skill: code-review }
  - { id: z, end: done }' '  - { from: a, to: z }')
expect_line '^P0 file: name "My_Flow" is not lowercase letters, digits and -' "bad name: P0"
check p0kind < <(pb p0kind '  - { id: a, skill: code-review, prompt: hi }
  - { id: b }
  - { id: z, end: done }' '  - { from: a, to: z }')
expect_line '^P0 a: has 2 kind keys \(skill, prompt\)' "two kinds: P0"
expect_line '^P0 b: has no kind key' "no kind: P0"
check p0ref < <(pb p0ref '  - { id: a, skill: code-review }
  - { id: a, prompt: again }
  - { id: z, end: done }' '  - { from: a, to: y }
  - { from: a, to: z, max: 0, colour: red }')
expect_line '^P0 a: id declared twice' "duplicate id: P0"
expect_line '^P0 edges\[0\]: to "y" is not a node' "unknown target: P0"
expect_line '^P0 edges\[1\]: max "0" is not a whole number' "max 0: P0"
expect_line '^P0 edges\[1\]: unknown key "colour"' "unknown edge key: P0"
check p0keys < <(pb p0keys '  - { id: a, prompt: hi, autopilot: true }
  - { id: g, gate: "Go?", options: [one] }
  - { id: z, end: done }' '  - { from: a, to: z }')
expect_line '^P0 a: "autopilot" does not apply to a prompt node' "autopilot on prompt: P0"
expect_line '^P0 g: options is not a list of 2 to 4 answers' "one option: P0"

# --- P1 to P3 graph ---
check p1 < <(pb p1 '  - { id: a, skill: code-review }
  - { id: orphan, prompt: "never reached" }
  - { id: z, end: done }' '  - { from: a, to: z }
  - { from: orphan, to: z }')
expect_status 3 "unreachable: findings"
expect_line '^P1 orphan: not reachable from start' "unreachable: P1"
check p2 < <(pb p2 '  - { id: a, skill: code-review }
  - { id: z, end: done }
  - { id: b, prompt: "stuck" }' '  - { from: a, to: b, when: "it fails" }
  - { from: a, to: z, when: else }')
expect_line '^P2 b: no end node is reachable' "dead end: P2"
expect_line '^P3 b: no edge out' "dead end: P3"
check p2none < <(pb p2none '  - { id: a, skill: code-review }
  - { id: b, prompt: x }' '  - { from: a, to: b }
  - { from: b, to: a, max: 2 }')
expect_line '^P2 file: no end node' "no end: P2"
check p3 < <(pb p3 '  - { id: a, skill: code-review }
  - { id: z, end: done }' '  - { from: a, to: z }
  - { from: z, to: a }')
expect_line '^P3 z: an end node has edges out' "edge out of end: P3"

# --- P4 and P5 conditions ---
check p4gate < <(pb p4gate '  - { id: a, gate: "Go?" }
  - { id: z, end: done }' '  - { from: a, to: z, when: "yes" }
  - { from: a, to: z, when: maybe }')
expect_line '^P4 a: option "no" is on 0 edges' "gate option missing: P4"
expect_line '^P4 a: edge to z has when "maybe", not one of the options yes, no' "gate unknown option: P4"
check p4else < <(pb p4else '  - { id: a, skill: code-review }
  - { id: b, prompt: fix }
  - { id: z, end: done }' '  - { from: a, to: z, when: else }
  - { from: a, to: b, when: "Critical findings" }
  - { from: b, to: z }')
expect_line '^P4 a: the conditions do not end with exactly one when: else' "else not last: P4"
check p4none < <(pb p4none '  - { id: a, skill: code-review }
  - { id: z, end: done }' '  - { from: a, to: z }
  - { from: a, to: z, when: else }')
expect_line '^P4 a: 1 of 2 edges out have no when' "edge without when: P4"
check p5 < <(pb p5 '  - { id: a, skill: code-review }
  - { id: z, end: done }' '  - { from: a, to: z, when: "all green" }')
expect_line '^P5 a: the only edge out has when "all green"' "lonely condition: P5"

# --- P6 loops ---
check p6 < <(pb p6 '  - { id: a, prompt: demo }
  - { id: b, prompt: fix }
  - { id: z, end: done }' '  - { from: a, to: b, when: "differences found" }
  - { from: a, to: z, when: else }
  - { from: b, to: a }')
expect_line '^P6 a: the loop a → b → a has no gate and no edge with max' "unbounded loop: P6"
check p6max < <(pb p6max '  - { id: a, prompt: demo }
  - { id: b, prompt: fix }
  - { id: z, end: done }' '  - { from: a, to: b, when: "differences found" }
  - { from: a, to: z, when: else }
  - { from: b, to: a, max: 3 }')
expect_status 0 "loop with max: clean"
check p6gate < <(pb p6gate '  - { id: a, prompt: demo }
  - { id: g, gate: "Accept?" }
  - { id: z, end: done }' '  - { from: a, to: g }
  - { from: g, to: z, when: "yes" }
  - { from: g, to: a, when: "no" }')
expect_status 0 "loop through a gate: clean"

# --- P7 skill names ---
check p7 < <(pb p7 '  - { id: a, chain: [myspec:feature-spec, myspec:no-such-skill, other:thing] }
  - { id: z, end: done }' '  - { from: a, to: z }')
expect_line '^P7 a: myspec has no skill "no-such-skill"' "unknown myspec skill: P7"
expect_no_line 'feature-spec"' "known myspec skill: no P7"
expect_no_line 'other:thing' "other plugin's skill: not checked"
check p7bare < <(pb p7bare '  - { id: a, skill: feature-plan }
  - { id: b, skill: code-reveiw }
  - { id: c, skill: code-review }
  - { id: z, end: done }' '  - { from: a, to: b }
  - { from: b, to: c }
  - { from: c, to: z }')
expect_status 3 "bare myspec name: findings"
expect_line '^P7 a: "feature-plan" is a myspec skill without its prefix' "bare myspec name: P7"
expect_line '^W7 b: "code-reveiw" is not a myspec skill' "unknown bare name: W7 warning"
expect_no_line '^W7 c:' "known built-in: no warning"
check w7 < <(pb w7 '  - { id: a, skill: code-reveiw }
  - { id: z, end: done }' '  - { from: a, to: z }')
expect_status 0 "warning only: exit 0"
expect_line '^playbook-check: no findings, 1 warning\(s\)$' "warning only: counted on the last line"
mkdir -p "$ROOT/proj/.claude/skills/demo-notes" "$ROOT/cfg/skills/my-notes"
touch "$ROOT/proj/.claude/skills/demo-notes/SKILL.md" "$ROOT/cfg/skills/my-notes/SKILL.md"
pb w7own '  - { id: a, skill: demo-notes }
  - { id: b, skill: my-notes }
  - { id: z, end: done }' '  - { from: a, to: b }
  - { from: b, to: z }' > "$ROOT/w7own.md"
OUTPUT=$(cd "$ROOT/proj" && CLAUDE_CONFIG_DIR="$ROOT/cfg" node "$SCRIPT" "$ROOT/w7own.md" 2>&1); STATUS=$?
expect_status 0 "project and user skills: clean"
expect_no_line '^W7' "a project or user skill gets no W7"
# Project skills are found from the playbook's project, not the current folder.
touch "$ROOT/proj/.myspec.json"
mkdir -p "$ROOT/proj/.ai/playbooks"
pb w7proj '  - { id: a, skill: demo-notes }
  - { id: z, end: done }' '  - { from: a, to: z }' > "$ROOT/proj/.ai/playbooks/w7proj.md"
OUTPUT=$(cd / && CLAUDE_CONFIG_DIR="$ROOT/cfg" node "$SCRIPT" "$ROOT/proj/.ai/playbooks/w7proj.md" 2>&1); STATUS=$?
expect_no_line '^W7' "a project skill is found from the playbook's project, run from another folder"

# A skill the person must type (disable-model-invocation) cannot be a node.
check typed < <(pb typed '  - { id: a, skill: myspec:playbook, args: "run x" }
  - { id: z, end: done }' '  - { from: a, to: z }')
expect_status 3 "a user-only myspec skill: refused"
expect_line '^P7 a: a playbook cannot run another playbook' "myspec:playbook as a node: says why"
check typed1 < <(pb typed1 '  - { id: a, chain: [myspec:feature-plan, myspec:init] }
  - { id: z, end: done }' '  - { from: a, to: z }')
expect_line '^P7 a: myspec:init runs only when the person types it' "user-only skill: says why"
# Only the person approves a PR (#968): args cannot carry --pr.
check prargs < <(pb prargs '  - { id: a, skill: myspec:feature-complete, args: "{feature} --pr" }
  - { id: z, end: done }' '  - { from: a, to: z }')
expect_status 3 "--pr in a feature-complete node's args: refused"
expect_line '^P8 a: ' "--pr in args: rule P8"
check prchain < <(pb prchain '  - { id: a, chain: [myspec:feature-implement, myspec:feature-complete], args: "--pr {feature}" }
  - { id: z, end: done }' '  - { from: a, to: z }')
expect_line '^P8 a: ' "--pr in a chain with feature-complete: refused"
for a in "{feature} '--pr'" '{feature} --pr=true' '{feature}, --pr, no questions' '{feature} (--pr)' '{feature} --PR'; do
  check prform < <(pb prform "  - { id: a, skill: myspec:feature-complete, args: \"$a\" }
  - { id: z, end: done }" '  - { from: a, to: z }')
  expect_line '^P8 a: ' "--pr as $a: refused"
done
check prother < <(pb prother '  - { id: a, skill: other:ship, args: "--pr" }
  - { id: b, skill: myspec:feature-complete, args: "{feature} --print" }
  - { id: z, end: done }' '  - { from: b, to: z }')
expect_status 0 "--pr of another plugin's skill, and a longer option: allowed"
mkdir -p "$ROOT/cfg/skills/typed-notes"
printf -- '---\nname: typed-notes\ndisable-model-invocation: true\n---\n' > "$ROOT/cfg/skills/typed-notes/SKILL.md"
pb typed2 '  - { id: a, chain: [myspec:feature-plan, typed-notes] }
  - { id: z, end: done }' '  - { from: a, to: z }' > "$ROOT/typed2.md"
OUTPUT=$(CLAUDE_CONFIG_DIR="$ROOT/cfg" node "$SCRIPT" "$ROOT/typed2.md" 2>&1); STATUS=$?
expect_line '^P7 a: typed-notes runs only when the person types it' "user-only user skill in a chain: refused"

# --- --list: project and shipped playbooks, with no shell listing ---
mkdir -p "$ROOT/lst"
pb modification '  - { id: a, skill: myspec:feature-plan }
  - { id: z, end: done }' '  - { from: a, to: z }' > "$ROOT/lst/modification.md"
pb mine '  - { id: a, skill: myspec:feature-plan }
  - { id: z, end: done }' '  - { from: a, to: z }' > "$ROOT/lst/mine.md"
OUTPUT=$(node "$SCRIPT" --list "$ROOT/lst" 2>&1); STATUS=$?
expect_status 0 "--list: exit 0"
expect_line '^mine	project	test$' "--list: a project playbook"
expect_line '^modification	project, replaces shipped	test$' "--list: a project file replaces a shipped one"
expect_line '^new-feature	shipped	' "--list: a shipped playbook"
[ "$(grep -c '^modification	' <<<"$OUTPUT")" = 1 ] && ok || fail "--list: a replaced playbook is listed once"
[ "$(grep -c '	shipped	' <<<"$OUTPUT")" = "$(( $(find "$PLUGIN/playbooks" -maxdepth 1 -name '*.md' | wc -l) - 1 ))" ] && ok || fail "--list: every other shipped playbook (output: $OUTPUT)"
OUTPUT=$(node "$SCRIPT" --list "$ROOT/none" 2>&1); STATUS=$?
expect_status 0 "--list with no project folder: exit 0"
expect_line '^new-feature	shipped	' "--list with no project folder: the shipped ones"

# --- findings go to stderr in --mermaid mode, with exit 3 ---
pb p5 '  - { id: a, skill: code-review }
  - { id: z, end: done }' '  - { from: a, to: z, when: "all green" }' > "$ROOT/p5.md"
OUTPUT=$(node "$SCRIPT" "$ROOT/p5.md" --mermaid 2>/dev/null); STATUS=$?
expect_status 3 "mermaid with findings: exit 3"
expect_no_line 'flowchart' "mermaid with findings: no graph on stdout"

# --- implicit edges: a node with no edge out goes to the next node ---
printf -- '---\nname: straight\ndescription: test\nstart: a\nnodes:\n  - { id: a, skill: code-review }\n  - { id: b, prompt: "Write the notes." }\n  - { id: z, end: done }\n---\n' > "$ROOT/straight.md"
OUTPUT=$(node "$SCRIPT" "$ROOT/straight.md" 2>&1); STATUS=$?
expect_status 0 "no edges key, straight list: no findings"
OUTPUT=$(node "$SCRIPT" "$ROOT/straight.md" --mermaid 2>&1); STATUS=$?
expect_line '^  n_a --> n_b$' "implicit edge a → b drawn"
expect_line '^  n_b --> n_z$' "implicit edge b → z drawn"
check mixed < <(pb mixed '  - { id: a, skill: code-review }
  - { id: b, prompt: "skipped by the edge" }
  - { id: c, prompt: "then this" }
  - { id: z, end: done }' '  - { from: a, to: c }')
expect_line '^P1 b: not reachable from start' "a written edge wins over the list order: b is skipped"
expect_no_line '^P3 c' "c goes on to z by the list"
check gatenoedge < <(pb gatenoedge '  - { id: a, gate: "Go?" }
  - { id: z, end: done }' '')
expect_line '^P3 a: no edge out' "a gate gets no implicit edge"

check w3 < <(pb w3 '  - { id: a, skill: code-review }
  - { id: b, prompt: "branch one, edge forgotten" }
  - { id: c, prompt: "branch two" }
  - { id: z, end: done }' '  - { from: a, to: b, when: "it needs b" }
  - { from: a, to: c, when: else }')
expect_status 0 "branch into a sibling branch: warning only"
expect_line '^W3 b: goes on to c by list order, and c is also another branch of a$' "W3 names the sibling"

# --- check nodes ---
check chk < <(pb chk '  - { id: a, prompt: "Fix it." }
  - { id: t, check: "make test" }
  - { id: z, end: done }' '  - { from: a, to: t }
  - { from: t, to: z, when: pass }
  - { from: t, to: a, when: fail, max: 3, on_max: stop }')
expect_status 0 "check loop with max: no findings"
OUTPUT=$(node "$SCRIPT" "$ROOT/chk.md" --mermaid 2>&1)
expect_line '^  n_t\{\{"make test"\}\}$' "check drawn as a hexagon"
expect_line 'n_t -->\|"fail, max 3, then stop"\| n_a' "on_max shown on the edge"
check chknomax < <(pb chknomax '  - { id: a, prompt: "Fix it." }
  - { id: t, check: "make test" }
  - { id: z, end: done }' '  - { from: a, to: t }
  - { from: t, to: z, when: pass }
  - { from: t, to: a, when: fail }')
expect_line '^P6 ' "a loop through a check still needs max"
check chkopts < <(pb chkopts '  - { id: a, check: "make test" }
  - { id: z, end: done }' '  - { from: a, to: z, when: ok }')
expect_line '^P4 a: option "pass" is on 0 edges' "check: pass edge required"
expect_line '^P4 a: edge to z has when "ok", not one of the options pass, fail' "check: other when refused"
check chkempty < <(pb chkempty '  - { id: a, check: "" }
  - { id: z, end: done }' '  - { from: a, to: z }')
expect_line '^P0 a: check is empty' "check: empty command"

# --- on_max ---
check omx < <(pb omx '  - { id: a, prompt: "x" }
  - { id: z, end: done }' '  - { from: a, to: z, on_max: stop }')
expect_line 'on_max without max' "on_max needs max"
check omv < <(pb omv '  - { id: a, prompt: "x" }
  - { id: b, prompt: "y" }
  - { id: z, end: done }' '  - { from: a, to: b }
  - { from: b, to: a, when: "again", max: 2, on_max: retry }
  - { from: b, to: z, when: else }')
expect_line 'on_max "retry" is not one of ask, stop, else' "on_max value checked"
check ome < <(pb ome '  - { id: a, prompt: "x" }
  - { id: b, prompt: "y" }
  - { id: z, end: done }' '  - { from: a, to: b }
  - { from: b, to: a, when: "again", max: 2, on_max: else }
  - { from: b, to: z, when: else }')
expect_status 0 "on_max: else with an else edge: no findings"
check omg < <(pb omg '  - { id: a, prompt: "x" }
  - { id: g, gate: "Again?" }
  - { id: z, end: done }' '  - { from: a, to: g }
  - { from: g, to: a, when: "yes", max: 2, on_max: else }
  - { from: g, to: z, when: "no" }')
expect_line "on_max: else needs a node whose edges are conditions; a gate's edges are its options" "on_max: else refused on a gate, with the reason"
check elsecheck < <(pb elsecheck '  - { id: a, skill: myspec:feature-plan }
  - { id: c, check: "true" }
  - { id: z, end: done }' '  - { from: a, to: c }
  - { from: c, to: a, when: pass, max: 2, on_max: else }
  - { from: c, to: z, when: fail }')
expect_line "a check's edges are its outcomes \(pass, fail\)" "on_max: else on a check names its outcomes"

# --- runs through a symlinked plugin path (review of #764) ---
ln -s "$PLUGIN/lib" "$ROOT/linked-lib"
OUTPUT=$(node "$ROOT/linked-lib/playbook-check.mjs" "$ROOT/mockup-first.md" 2>&1); STATUS=$?
expect_line '^playbook-check: no findings$' "symlinked path: still runs"

printf '%d passed, %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
