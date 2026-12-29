#!/usr/bin/env bash
# Tests for lib/mockup-config-check.mjs: update's list of the mockup blueprint
# questions a generated ${aiDir}/conventions/mockup-design.md was never asked
# in their current form (rows of the blueprint's *Question changes* table
# newer than the file's myspec_version stamp), and --stamp, which writes only
# that frontmatter line, with the plugin's own version.
#
# Usage: mockup-config-check.test.sh [path-to-script]

set -uo pipefail

HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
SCRIPT="${1:-$HERE/../mockup-config-check.mjs}"
REAL_BLUEPRINT="$HERE/../../blueprints/mockup.md"
PLUGIN_VERSION=$(sed -n 's/.*"frameworkVersion": *"\([^"]*\)".*/\1/p' "$HERE/../../framework-files/manifest.json" | head -1)

if [ ! -f "$SCRIPT" ]; then
  echo "FATAL: script not found: $SCRIPT" >&2
  exit 1
fi

ROOT=$(cd "$(mktemp -d)" && pwd -P)
REPO="$ROOT/proj"
FILE="$REPO/ai/conventions/mockup-design.md"
BLUEPRINT="$ROOT/mockup.md"
trap 'rm -rf "$ROOT"' EXIT

PASS=0
FAIL=0
ok()   { PASS=$((PASS + 1)); }
fail() { FAIL=$((FAIL + 1)); printf 'FAIL  %s\n' "$1" >&2; }

expect_status() {   # expect_status <code> <description>
  if [ "$STATUS" = "$1" ]; then ok; else fail "$2 (exit $STATUS, want $1; output: $OUTPUT)"; fi
}
expect_line() {     # expect_line <regex> <description>
  if grep -Eq -- "$1" <<<"$OUTPUT"; then ok; else fail "$2 (no line matching: $1)"; fi
}
expect_no_line() {  # expect_no_line <regex> <description>
  if grep -Eq -- "$1" <<<"$OUTPUT"; then fail "$2 (unexpected line matching: $1)"; else ok; fi
}
expect_file() {     # expect_file <expected content> <description>
  if [ "$(cat "$FILE")" = "$1" ]; then ok; else fail "$2 (got: $(cat "$FILE"))"; fi
}

run() { OUTPUT=$(cd "$REPO" && node "$SCRIPT" --blueprint "$BLUEPRINT" "$@" 2>&1 </dev/null); STATUS=$?; }

mkdir -p "$(dirname "$FILE")"
printf '{"aiDir":"ai"}\n' > "$REPO/.myspec.json"

# table <rows…>: a blueprint whose Question changes table holds the rows. A
# row given with three cells gets an empty fourth (Present when); $RENAMES
# holds the Heading renames rows.
RENAMES=''
table() {
  {
    printf '# Blueprint: Mockup\n\n## Question changes\n\nIntro.\n\n| Question | Writes | Since | Present when |\n|---|---|---|---|\n'
    for r in "$@"; do
      case "$r" in
        '') printf '\n' ;;
        *'|'*'|'*'|'*'|'*'|'*) printf '%s\n' "$r" ;;
        *) printf '%s |\n' "$r" ;;
      esac
    done
    # shellcheck disable=SC2016 # literal backticks in a markdown table
    printf '\n### Writes forms\n\nThe *Writes* cell forms:\n\n| Form | Example | How |\n|---|---|---|\n| `## X (new section)` | ex | how |\n\n## Heading renames\n\n| Old | New | Since |\n|---|---|---|\n'
    printf '%s' "$RENAMES"
    printf '\n## Output Location\n| Q15 | Outside | 5.0.0 |\n'
  } > "$BLUEPRINT"
}

stamped_file() { printf -- '---\ntitle: "Mockup Design Conventions"\nmyspec_version: %s\n---\n\n## Always\n| Rule | Detail |\n' "$1" > "$FILE"; }

table '| Q13 | ## Motion (new section) | 3.8.0 |' '| 2 | ## Style baseline (in section) | v4.0 |'

# --- 1. the shipped blueprint parses -----------------------------------------

# Rows carry the release they ship in, which can be newer than the manifest
# until /release bumps it, so only parsing is asserted: exit 0 or 3, never 2.
stamped_file "$PLUGIN_VERSION"
OUTPUT=$(cd "$REPO" && node "$SCRIPT" 2>&1 </dev/null); STATUS=$?
if [ "$STATUS" = 0 ] || [ "$STATUS" = 3 ]; then ok; else fail "shipped blueprint does not parse (exit $STATUS): $OUTPUT"; fi
printf '# Mockup Design Conventions\n' > "$FILE"
OUTPUT=$(cd "$REPO" && node "$SCRIPT" 2>&1 </dev/null); STATUS=$?
expect_line '^ask: Q2  writes: ## Component library \(replaces section\)  \(since 1\.21\.0\)$' "shipped Q2 row offered to an unstamped v1.20.0 file"

# --- 2. only rows newer than the stamp, only the section's first table -------

stamped_file 3.7.0
run
expect_status 3 "newer rows exit 3"
expect_line '^file: ai/conventions/mockup-design\.md  myspec_version: 3\.7\.0$' "file and stamp"
expect_line '^ask: Q13  writes: ## Motion \(new section\)  \(since 3\.8\.0\)$' "Q13 offered"
expect_line '^ask: Q2  writes: ## Style baseline \(in section\)  \(since 4\.0\.0\)$' "bare number and loose v4.0 read"
expect_no_line 'Q15|Form|ask: Q?X' "forms table and rows outside the section ignored"
expect_line '^mockup-config-check: 0 rename\(s\) to apply, 2 question\(s\) to ask$' "summary"

stamped_file 3.8.0
run
expect_no_line '^ask: Q13 ' "a row is not newer than its own version"

stamped_file '"v4.0" # quoted, commented'
run
expect_status 0 "quoted loose stamp with a comment reads as 4.0.0"

# One row per question: the newest form of a question changed twice.
table '| Q2 | ## Style baseline (in section) | 3.8.0 |' '| Q2 | ## Style baseline (replaces section) | 3.9.0 |' '| Q13 | ## Motion (new section) | 3.8.0 |'
stamped_file 3.7.0
run
expect_line '^ask: Q2  writes: ## Style baseline \(replaces section\)  \(since 3\.9\.0\)$' "newest Q2 row asked"
if [ "$(grep -c '^ask: Q2 ' <<<"$OUTPUT")" = 1 ]; then ok; else fail "Q2 asked more than once: $OUTPUT"; fi
expect_line '^mockup-config-check: 0 rename\(s\) to apply, 2 question\(s\) to ask$' "deduped summary"
table '| Q2 | ## Style baseline (in section) | 3.8.0 |' '| Q2 | ## Component library (replaces section) | 3.9.0 |'
run
expect_line '^ask: Q2  writes: ## Style baseline \(in section\)  \(since 3\.8\.0\)$' "a Q2 change to another target is kept"
expect_line '^ask: Q2  writes: ## Component library \(replaces section\)' "and the newer target asked too"
table '| Q2 | ## Style baseline (in section) | 3.8.0 |' '| Q2 | ## Style baseline (replaces section) | 3.9.0 |'
stamped_file 3.7.0
stamped_file 3.8.5
run
expect_line '^ask: Q2  writes: ## Style baseline \(replaces section\)' "only the change after the stamp"

# Blank lines between rows are part of the table.
table '| Q13 | ## Motion (new section) | 3.8.0 |' '' '| Q14 | ## Print (new section) | 3.9.0 |'
stamped_file 3.7.0
run
expect_line '^ask: Q14 ' "a row after a blank line is read"

# An escaped pipe is a literal pipe in its cell.
# shellcheck disable=SC2016 # literal backticks in a markdown row
table '| Q14 | ## Notes \| misc (new section) | 3.9.0 | |'
run
expect_status 3 "escaped pipe row readable"
# shellcheck disable=SC2016 # literal backticks in the expected line
expect_line '^ask: Q14  writes: ## Notes \| misc \(new section\)' "escaped pipe unescaped in the Writes cell"

# --- 3. a row it cannot read stops the check ---------------------------------

for bad in 'Q13 | Motion | 3.8.0 |' 'Some prose after the table.' '| Q13 | Motion | soon |' '| Q13 | Motion |' '| Q13 | ## Motion (new section) | 3.8.0 | note | extra |' '| Thirteen | Motion | 3.8.0 |' '| Q13 |  | 3.8.0 |'; do
  table "$bad"
  run
  expect_status 2 "unreadable row exits 2: $bad"
  expect_line 'cannot read the ## Question changes (line|row)' "unreadable line named: $bad"
done
# A Writes cell must use a known form.
for bad in '| Q13 | ## Motion (new) | 3.8.0 |' '| Q13 | Motion | 3.8.0 |' '| Q13 | .myspec.json mockups | 3.8.0 |'; do
  table "$bad"
  run
  expect_status 2 "unknown Writes form exits 2: $bad"
  expect_line 'names no known Writes form' "unknown form named: $bad"
done
table '| Q13 | .myspec.json mockups.commands.audit | 3.8.0 |'
stamped_file 3.7.0
run
expect_line '^ask: Q13  writes: \.myspec\.json mockups\.commands\.audit ' "a .myspec.json key form is read"

# A table without its header line would lose its first row.
printf '## Question changes\n\n| Q2 | ## X (new section) | 3.0.0 | |\n| Q3 | ## Y (new section) | 3.0.0 | |\n\n## Heading renames\n\n| Old | New | Since |\n|---|---|---|\n' > "$BLUEPRINT"
run
expect_status 2 "a table without its header row exits 2"
expect_line 'must start with its header row' "missing header named"

# A trailing space on the section heading still finds it.
printf '## Question changes \n\n| Question | Writes | Since | Present when |\n|---|---|---|---|\n| Q13 | ## Motion (new section) | 3.8.0 | |\n\n## Heading renames\n\n| Old | New | Since |\n|---|---|---|\n' > "$BLUEPRINT"
stamped_file 3.7.0
run
expect_line '^ask: Q13 ' "heading with a trailing space found"

table '| Q13 | ## Motion (new section) | 3.8.0 |'

# --- 3b. what the file already holds is not asked (#428) --------------------

table '| Q2 | ## Component library (replaces section) | 1.21.0 | Configured against: |' '| Q13 | ## Motion (new section) | 3.8.0 |'
printf -- '---\nmyspec_version: 1.20.0\n---\n\n## Component library\n@corp/ui\nConfigured against: @corp/ui@4.2.0\n\n## Motion\nNone.\n' > "$FILE"
run
expect_status 0 "everything the rows write is already there"
expect_line '^present: Q2  writes: ## Component library' "Q2 reported present by its Present when text"
expect_line '^present: Q13  writes: ## Motion \(new section\)' "a new section whose heading exists is present"
expect_line ', 2 already present$' "present rows counted apart"

# shellcheck disable=SC2016 # literal code fence
printf -- '---\nmyspec_version: 1.20.0\n---\n\n## Component library\n@corp/ui\n\n```md\n## Motion\n```\n\n## Detection patterns\nConfigured against: elsewhere\n' > "$FILE"
run
expect_status 3 "missing text and a fenced heading are not present"
expect_line '^ask: Q2  writes: ## Component library' "pin outside its section does not count"
expect_line '^ask: Q13  writes: ## Motion' "a heading inside a code fence does not count"

# shellcheck disable=SC2016 # literal code fence
printf -- '---\nmyspec_version: 1.20.0\n---\n\n## Component library\n```\nConfigured against: x@1\n```\n' > "$FILE"
run
expect_line '^ask: Q2  writes: ## Component library' "present text inside a code fence does not count"

printf -- '---\nmyspec_version: 1.20.0\n---\n\n## Component library\nConfigured against: in-repo (evolves with the repo)\n' > "$FILE"
OUTPUT=$(cd "$REPO" && node "$SCRIPT" 2>&1 </dev/null); STATUS=$?
expect_line '^present: Q2  writes: ## Component library \(replaces section\)' "shipped Q2 row present once the pin is there"

# A ``` fence closes only on a bare fence line, never on ```md.
# shellcheck disable=SC2016 # literal code fences
printf -- '---\nmyspec_version: 1.20.0\n---\n\n## Detection patterns\n```\nExample:\n```md\n## Fake\n```\n\n## Component library\nConfigured against: x@1\n' > "$FILE"
OUTPUT=$(cd "$REPO" && node "$SCRIPT" 2>&1 </dev/null); STATUS=$?
expect_line '^present: Q2 ' "heading after a fence quoting an md fence opener is still found"

# No component library: the "(none" answer proves Q2 was asked.
printf -- '---\nmyspec_version: 1.20.0\n---\n\n## Component library\n(none — plain semantic HTML/CSS)\n' > "$FILE"
OUTPUT=$(cd "$REPO" && node "$SCRIPT" 2>&1 </dev/null); STATUS=$?
expect_line '^present: Q2 ' "a (none …) Component library counts as answered"

# Headings: closing #s and extra spaces match; an indented code line is no heading.
printf -- '---\nmyspec_version: 1.20.0\n---\n\n##   Component library  ##\nConfigured against: x@1\n' > "$FILE"
OUTPUT=$(cd "$REPO" && node "$SCRIPT" 2>&1 </dev/null); STATUS=$?
expect_line '^present: Q2 ' "closing hashes and extra spaces normalised"
printf -- '---\nmyspec_version: 1.20.0\n---\n\nExample:\n\n    ## Component library\n    Configured against: x@1\n' > "$FILE"
OUTPUT=$(cd "$REPO" && node "$SCRIPT" 2>&1 </dev/null); STATUS=$?
expect_line '^ask: Q2 ' "a heading in an indented code block does not count"

# Present when is matched as written: "(none of …)" or a skipped Q2 is no answer.
printf -- '---\nmyspec_version: 1.20.0\n---\n\n## Component library\nUses Foo (none of the old widgets)\n' > "$FILE"
OUTPUT=$(cd "$REPO" && node "$SCRIPT" 2>&1 </dev/null); STATUS=$?
expect_line '^ask: Q2 ' "a stray (none … is not the Q2 answer"
printf -- '---\nmyspec_version: 1.20.0\n---\n\n## Component library\n(none configured)\n' > "$FILE"
OUTPUT=$(cd "$REPO" && node "$SCRIPT" 2>&1 </dev/null); STATUS=$?
expect_line '^ask: Q2 ' "a skipped Q2 is asked again"
printf -- '---\nmyspec_version: 1.20.0\n---\n\n## Component library\n<!-- Configured against: x -->\n\n    Configured against: y\n' > "$FILE"
OUTPUT=$(cd "$REPO" && node "$SCRIPT" 2>&1 </dev/null); STATUS=$?
expect_line '^ask: Q2 ' "a pin in an HTML comment or indented code does not count"

# A new section already written at another level or case counts.
table '| Q13 | ## Motion (new section) | 3.8.0 |'
printf -- '---\nmyspec_version: 3.7.0\n---\n\n### motion\nx\n' > "$FILE"
run
expect_line '^present: Q13 ' "### motion counts for ## Motion (new section)"

# --- 3c. heading renames are applied, not asked (#427) ------------------------

RENAMES='| ## Detection patterns | ## Pattern checks | 3.8.0 |
| ## Pattern checks | ## Checks | 3.9.0 |
'
table '| Q13 | ## Motion (new section) | 3.8.0 |'
# shellcheck disable=SC2016 # literal code fence
printf -- '---\r\nmyspec_version: 3.7.0\r\n---\r\n\r\n## Detection patterns\r\n- x\r\n\r\n```\r\n## Detection patterns\r\n```\r\n\r\n## Motion\r\n' > "$FILE"
run
expect_status 3 "pending renames exit 3"
expect_line '^rename: ## Detection patterns -> ## Pattern checks  \(since 3\.8\.0\)$' "first rename listed"
expect_line '^rename: ## Pattern checks -> ## Checks  \(since 3\.9\.0\)$' "chained rename listed"
expect_line '^mockup-config-check: 2 rename\(s\) to apply, 0 question\(s\) to ask, 1 already present$' "renames summary"
run --apply-renames
expect_status 0 "apply exits 0"
expect_line '^mockup-config-check: 2 heading\(s\) renamed$' "apply summary"
if grep -q $'^## Checks\r$' "$FILE" && [ "$(grep -c '^## Detection patterns' "$FILE")" = 1 ] && [ "$(grep -c $'\r$' "$FILE")" = 12 ]; then ok; else fail "rename wrong (fenced copy must stay, CRLF kept): $(od -c "$FILE" | head -8)"; fi
run
expect_status 0 "renamed file is clean"
expect_no_line '^rename:' "no rename left"

printf -- '---\nmyspec_version: 3.7.0\n---\n\n## Pattern checks\nold\n\n## Checks\nnew\n' > "$FILE"
run
expect_status 3 "both headings exit 3"
expect_line '^conflict: ## Pattern checks and ## Checks both exist; merge ## Pattern checks into ## Checks by hand' "both headings reported as a conflict"
expect_no_line '^rename: ## Pattern checks' "no rename onto a heading the file already has"
run --apply-renames
if [ "$(grep -c '^## Checks$' "$FILE")" = 1 ] && grep -q '^## Pattern checks$' "$FILE"; then ok; else fail "conflict was renamed: $(cat "$FILE")"; fi

printf -- '---\nmyspec_version: 9.9.9\n---\n\n## Detection patterns\n' > "$FILE"
run
expect_line '^rename: ## Detection patterns -> ## Pattern checks' "a rename applies whatever the stamp"

# A chain whose end already exists is a conflict; nothing is renamed.
RENAMES='| ## A | ## B | 3.8.0 |
| ## B | ## C | 3.9.0 |
'
table '| Q13 | ## Motion (new section) | 3.8.0 |'
printf -- '---\nmyspec_version: 3.7.0\n---\n\n## A\nold\n\n## C\nnew\n' > "$FILE"
BEFORE=$(cat "$FILE")
run
expect_line '^conflict: ## A and ## C both exist' "chain end already present is a conflict"
expect_no_line '^rename:' "no first step applied"
run --apply-renames
if [ "$(cat "$FILE")" = "$BEFORE" ]; then ok; else fail "chain conflict wrote the file: $(cat "$FILE")"; fi

# A chain that returns to its start changes nothing and is no conflict.
RENAMES='| ## A | ## B | 3.8.0 |
| ## B | ## A | 3.9.0 |
'
table '| Q13 | ## A (in section) | 3.9.0 | x |'
printf -- '---\nmyspec_version: 3.7.0\n---\n\n## A\nx\n' > "$FILE"
run
expect_status 0 "a reverted rename changes nothing"
expect_no_line '^(rename|conflict):' "no rename or conflict for a reverted rename"
expect_line '^present: Q13 ' "a question on the reverted name is accepted"

# --apply-renames reports conflicts it left.
RENAMES='| ## Old | ## New | 3.8.0 |
'
table '| Q13 | ## Motion (new section) | 3.8.0 |'
printf -- '---\nmyspec_version: 3.7.0\n---\n\n## Old\n\n## New\n' > "$FILE"
run --apply-renames
expect_status 3 "apply with a conflict left exits 3"
expect_line '^conflict: ## Old and ## New both exist' "apply prints the conflict"

# Questions are judged against the file as renamed.
RENAMES='| ## Component library | ## UI kit | 3.8.0 |
'
table '| Q13 | ## UI kit (in section) | 3.8.0 | Theme: |'
printf -- '---\nmyspec_version: 3.7.0\n---\n\n## Component library\nTheme: dark\n' > "$FILE"
run
expect_line '^present: Q13  writes: ## UI kit \(in section\)' "present text found under the heading's new name"

# A question row may not target a heading a rename moves away.
table '| Q13 | ## Component library (in section) | 3.8.0 | Theme: |'
run
expect_status 2 "question row on a renamed-away heading exits 2"
expect_line 'targets "## Component library", which ## Heading renames renames to "## UI kit"' "conflicting tables named"

RENAMES='| Detection patterns | ## Checks | 3.8.0 |
'
table '| Q13 | ## Motion (new section) | 3.8.0 |'
run
expect_status 2 "a rename cell without ## exits 2"
expect_line 'cannot read the ## Heading renames row' "bad rename row named"
RENAMES=''
table '| Q13 | ## Motion (new section) | 3.8.0 |'
printf '## Question changes\n\n| Question | Writes | Since | Present when |\n|---|---|---|---|\n' > "$ROOT/norenames.md"
OUTPUT=$(cd "$REPO" && node "$SCRIPT" --blueprint "$ROOT/norenames.md" 2>&1 </dev/null); STATUS=$?
expect_status 2 "a blueprint without Heading renames exits 2"
grep -q '^## Heading renames$' "$REAL_BLUEPRINT" && ok || fail "shipped blueprint lost its Heading renames heading"

# --- 4. unstamped and odd files ----------------------------------------------

printf '# Mockup Design Conventions\n' > "$FILE"
run
expect_status 3 "no frontmatter counts as the base version"
expect_line '^file: .*  myspec_version: unstamped \(counted as 1\.20\.0\)$' "unstamped reported"

printf '\xef\xbb\xbf---\r\nmyspec_version: 4.0.0\r\n---\r\n' > "$FILE"
run
expect_status 0 "BOM and CRLF frontmatter: stamp read"

printf -- '\n\n---\nmyspec_version: 4.0.0\n---\n' > "$FILE"
run
expect_line 'myspec_version: unstamped' "frontmatter must start on line 1"
run --stamp
expect_status 2 "a block after blank lines is refused, never given a second one"
if [ "$(grep -c '^---$' "$FILE")" = 2 ]; then ok; else fail "file changed: $(cat "$FILE")"; fi

printf -- '---\n\nSome intro\n\n---\n\n## Always\n' > "$FILE"
run --stamp
expect_status 2 "a pair of horizontal rules is not frontmatter"
if ! grep -q myspec_version "$FILE"; then ok; else fail "stamp written into the body: $(cat "$FILE")"; fi

printf -- '---\ntitle: x\n---- note\nmyspec_version: 4.0.0\n---\n' > "$FILE"
run
expect_line 'myspec_version: unstamped' "a ---- line is not YAML, so the block is not frontmatter"
printf -- '---\ntitle: x\n--- \n\nbody\n\n---\nmore\n' > "$FILE"
run --stamp
if [ "$(sed -n 3p "$FILE")" = "myspec_version: $PLUGIN_VERSION" ] && [ "$(sed -n 4p "$FILE")" = '--- ' ]; then ok; else fail "stamp not inside a frontmatter closed by '--- ': $(cat "$FILE")"; fi

# --- 4b. a pre-release stamp sits below its release ---------------------------

MOD=$(cd "$(dirname "$SCRIPT")" && pwd -P)/$(basename "$SCRIPT")
for c in "3.17.0 3.17.0-beta.1 true" "3.17.0 3.17.0 false" "3.16.0 3.17.0-beta.1 false" "3.18.0 3.17.0 true"; do
  read -r since stamp want <<EOF
$c
EOF
  got=$(node --input-type=module -e "import { newerThan } from '$MOD'; console.log(newerThan('$since', '$stamp'))")
  [ "$got" = "$want" ] && ok || fail "newerThan $since $stamp: want $want, got $got"
done
got=$(node --input-type=module -e "import { stampVersion } from '$MOD'; console.log([stampVersion('v3.17.0-beta.1'), stampVersion('3.17'), stampVersion('x')].map(String).join(' '))")
[ "$got" = "3.17.0-beta.1 3.17.0 null" ] && ok || fail "stampVersion keeps the pre-release (got $got)"

# --- 5. --stamp writes only the stamp line, with the plugin's version --------

stamped_file 3.0.0
BODY=$(tail -n +4 "$FILE")
run --stamp
expect_status 0 "stamp exits 0"
expect_line "^stamped: ai/conventions/mockup-design\.md  myspec_version: $PLUGIN_VERSION\$" "stamped with the plugin manifest version"
if [ "$(sed -n 3p "$FILE")" = "myspec_version: $PLUGIN_VERSION" ] && [ "$(tail -n +4 "$FILE")" = "$BODY" ]; then ok; else fail "stamp touched more than its line: $(cat "$FILE")"; fi

printf -- '---\ntitle: x\n---\nbody\n' > "$FILE"
run --stamp
expect_file "$(printf -- '---\ntitle: x\nmyspec_version: %s\n---\nbody' "$PLUGIN_VERSION")" "missing stamp key added before the closing ---"

printf '\xef\xbb\xbf---\r\nmyspec_version: 3.0.0\r\n---\r\nbody\n' > "$FILE"
run --stamp
if [ "$(head -c 3 "$FILE" | od -An -tx1 | tr -d ' ')" = efbbbf ]; then ok; else fail "BOM dropped"; fi
if [ "$(grep -c $'\r$' "$FILE")" = 3 ] && grep -q $'^myspec_version: .*\r$' "$FILE"; then ok; else fail "CRLF endings not kept"; fi

printf -- '---\ntitle: x\nbody\n' > "$FILE"
run --stamp
expect_status 2 "an unclosed frontmatter is refused"
expect_line 'no closed frontmatter block' "refusal named"
expect_file "$(printf -- '---\ntitle: x\nbody')" "unclosed frontmatter left untouched"

printf '## Always\nbody\n' > "$FILE"
run --stamp
expect_status 2 "a file without frontmatter is refused, never given a block"
expect_file "$(printf '## Always\nbody')" "file without frontmatter untouched"

# --root defaults to the nearest directory holding .myspec.json.
stamped_file 3.7.0
mkdir -p "$REPO/packages/preview"
OUTPUT=$(cd "$REPO/packages/preview" && node "$SCRIPT" --blueprint "$BLUEPRINT" 2>&1 </dev/null); STATUS=$?
expect_line '^file: ai/conventions/mockup-design\.md  myspec_version: 3\.7\.0$' "found from a subdirectory"

# --- 6. errors -----------------------------------------------------------------

stamped_file 3.0.0
run --stamp 3.9.0
expect_status 2 "--stamp takes no value"
run --bogus x
expect_status 2 "unknown flag exits 2"
run toString x
expect_status 2 "an Object.prototype name is not a flag"
chmod 444 "$FILE"
run --stamp
chmod 644 "$FILE"
expect_status 2 "read-only file exits 2, not a crash"
expect_line '^mockup-config-check: .*(EACCES|permission denied)' "write error named"
cp "$BLUEPRINT" "$REPO/bp.md"
OUTPUT=$(cd "$ROOT" && node "$SCRIPT" --root proj --blueprint bp.md 2>&1 </dev/null); STATUS=$?
expect_line '^file: ai/conventions/mockup-design\.md ' "--blueprint resolves against --root, like --file"
rm "$REPO/bp.md"
printf '# no table\n' > "$ROOT/empty.md"
OUTPUT=$(cd "$REPO" && node "$SCRIPT" --blueprint "$ROOT/empty.md" 2>&1 </dev/null); STATUS=$?
expect_status 2 "blueprint without the section exits 2"
rm "$FILE"
run
expect_status 4 "missing file exits 4"

mkdir -p "$REPO/.ai/conventions"
printf '{"aiDir":""}\n' > "$REPO/.myspec.json"
printf -- '---\nmyspec_version: 4.0.0\n---\n' > "$REPO/.ai/conventions/mockup-design.md"
run
expect_line '^file: \.ai/conventions/mockup-design\.md ' "empty aiDir resolves to the schema default"

grep -q '^## Question changes$' "$REAL_BLUEPRINT" && ok || fail "shipped blueprint lost its Question changes heading"

printf '\nmockup-config-check: %d passed, %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
